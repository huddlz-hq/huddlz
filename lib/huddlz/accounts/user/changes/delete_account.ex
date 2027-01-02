defmodule Huddlz.Accounts.User.Changes.DeleteAccount do
  @moduledoc """
  Everything a person's own account deletion sets in motion.

  The row stays so that records which must keep an author (a huddl's
  creator, a past attendance, an audit version) still point somewhere, but
  nothing personal remains on it: the email becomes an unreachable
  placeholder, the name reads "Deleted member", and the password, home
  location, pending email change and preferences are cleared. The person
  can come back later with the same address, unless a report on them is still
  open: then `Huddlz.Accounts.Mailbox` holds the inbox until every report is
  handled, so deleting the account does not escape a suspension.

  Inside the transaction: every stored token is revoked, API keys are
  destroyed, profile pictures, chat messages, group watches, stickers,
  everything they left Outside and the record of which days they used huddlz
  are removed, upcoming RSVP and waitlist spots are released, and the person
  leaves every group they do not own. Groups they own are archived, so members
  keep read-only history; archiving needs no upcoming huddlz, so those are
  cancelled first and their attendees told.

  Everything a nested write records is attributed to the person through
  `Huddlz.Audit.nested_opts/2`.
  """

  use Ash.Resource.Change

  alias Huddlz.Accounts.{ActiveDay, Credentials, Mailbox, ProfilePicture, Sticker, User}

  alias Huddlz.Communities.{
    Group,
    GroupInvitation,
    GroupLock,
    GroupMember,
    GroupWatch,
    Huddl,
    HuddlMessage,
    ReleaseSpots,
    WatchDay
  }

  alias Huddlz.Communities.Huddl.Changes.LockedHuddl
  alias Huddlz.Notifications.Notification
  alias Huddlz.Outside.{Character, Feedback, Visit, Wave}

  require Ash.Query

  @display_name "Deleted member"
  @cancellation_reason "The organizer closed their huddlz account."

  @doc "The name a deleted account is shown as."
  def display_name, do: @display_name

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.force_change_attributes(%{
      email: "deleted-#{changeset.data.id}@deleted.huddlz.invalid",
      display_name: @display_name,
      role: :user,
      hashed_password: nil,
      pending_email_change: nil,
      email_change_resends: [],
      confirmation_resends: [],
      confirmation_destination: nil,
      home_location: nil,
      home_latitude: nil,
      home_longitude: nil,
      home_time_zone: nil,
      notification_preferences: %{},
      push_preferences: %{},
      coming_up_times: [],
      reminder_times: [],
      rules_check_agreed_at: nil,
      deleted_at: DateTime.utc_now()
    })
    |> Ash.Changeset.before_action(&cut_ties/1)
  end

  defp cut_ties(%{data: %User{} = user} = changeset) do
    opts = Huddlz.Audit.nested_opts(changeset)

    owned_groups = hold_in_order(user)
    Credentials.revoke_tokens(user)
    Credentials.destroy_api_keys(user, opts)
    remove_profile_pictures(user, opts)
    destroy_chat_messages(user, opts)
    destroy_all(Notification, user)
    destroy_all(GroupWatch, user)
    destroy_all(WatchDay, user)
    destroy_all(ActiveDay, user)
    destroy_all(Sticker, user)
    Enum.each([Character, Wave, Visit, Feedback], &destroy_all(&1, user))
    destroy_invitations(user, changeset.data.email, opts)

    # Owned groups close first: their huddlz are cancelled, so no one is
    # given a seat at a huddl that is cancelled in the same breath.
    archive_owned_groups(owned_groups, opts)
    leave_groups(user, opts)
    ReleaseSpots.release_upcoming(user, opts)
    hold_inbox(changeset)
  end

  # An address the person never confirmed may be someone else's.
  defp hold_inbox(%{data: %{confirmed_at: nil}} = changeset), do: changeset

  defp hold_inbox(%{data: user} = changeset) do
    if Ash.load!(user, :open_report_count, authorize?: false).open_report_count > 0,
      do:
        Ash.Changeset.force_change_attribute(
          changeset,
          :held_inbox,
          Mailbox.fingerprint(user.email)
        ),
      else: changeset
  end

  defp remove_profile_pictures(user, opts) do
    ProfilePicture
    |> Ash.Query.filter(user_id == ^user.id and is_nil(deleted_at))
    |> update_each(:soft_delete, %{}, opts)
  end

  defp destroy_chat_messages(user, opts) do
    HuddlMessage
    |> Ash.Query.filter(author_id == ^user.id)
    |> destroy_each(:destroy, opts)
  end

  defp destroy_all(resource, user) do
    %{status: :success} =
      resource
      |> Ash.Query.filter(user_id == ^user.id)
      |> Ash.bulk_destroy(:destroy, %{},
        authorize?: false,
        strategy: [:atomic, :atomic_batches, :stream],
        return_errors?: true,
        stop_on_error?: true
      )
  end

  defp destroy_invitations(user, original_email, opts) do
    GroupInvitation
    |> Ash.Query.filter(invitee_id == ^user.id or email == ^original_email)
    |> destroy_each(:destroy, opts)
  end

  # Lock every group the closure will archive or leave before holding a
  # membership, invitation or huddl. The exclusive account lifecycle lock
  # stabilizes new memberships, transfers and spots while we enumerate them.
  defp hold_in_order(user) do
    owned_groups =
      Group
      |> Ash.Query.for_read(:read_with_archived, %{}, authorize?: false)
      |> Ash.Query.filter(owner_id == ^user.id or exists(group_members, user_id == ^user.id))
      |> Ash.Query.select([:id, :owner_id])
      |> Ash.Query.sort(id: :asc)
      |> Ash.read!(authorize?: false)
      |> Enum.map(fn group ->
        if group.owner_id == user.id,
          do: GroupLock.take(group.id),
          else: GroupLock.hold(group.id)
      end)
      |> Enum.filter(&match?(%Group{owner_id: owner_id} when owner_id == user.id, &1))

    GroupMember
    |> Ash.Query.filter(user_id == ^user.id)
    |> Ash.Query.select(:id)
    |> Ash.Query.sort(id: :asc)
    |> Ash.Query.lock("FOR UPDATE")
    |> Ash.read!(authorize?: false)

    owned_ids = Enum.map(owned_groups, & &1.id)

    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(
      (group_id in ^owned_ids and (not published or live)) or
        (ends_at > now() and not cancelled and exists(attendees, user_id == ^user.id))
    )
    |> LockedHuddl.hold_in_order()

    owned_groups
  end

  defp archive_owned_groups(owned_groups, opts) do
    Enum.each(owned_groups, fn group ->
      destroy_draft_huddlz(group, opts)

      if is_nil(group.archived_at) do
        cancel_upcoming_huddlz(group, opts)
        destroy(group, :archive, opts)
      end
    end)
  end

  defp destroy_draft_huddlz(group, opts) do
    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle, %{}, authorize?: false)
    |> Ash.Query.filter(group_id == ^group.id and not published)
    |> destroy_each(:destroy_for_account_deletion, opts)
  end

  defp cancel_upcoming_huddlz(group, opts) do
    Huddl
    |> Ash.Query.for_read(:archive_blockers, %{}, authorize?: false)
    |> Ash.Query.filter(group_id == ^group.id)
    |> update_each(:cancel, %{cancellation_reason: @cancellation_reason}, opts)
  end

  defp leave_groups(user, opts) do
    GroupMember
    |> Ash.Query.filter(user_id == ^user.id and role != :owner)
    |> Ash.Query.sort(group_id: :asc)
    |> destroy_each(:leave_group, opts)
  end

  # One record at a time, in the order read, so each write runs its own
  # changes and is recorded in the audit history.
  defp update_each(query, action, input, opts) do
    query
    |> Ash.read!(authorize?: false)
    |> Enum.each(fn record ->
      record
      |> Ash.Changeset.for_update(action, input, opts)
      |> Ash.update!(authorize?: false)
    end)
  end

  defp destroy_each(query, action, opts) do
    query
    |> Ash.read!(authorize?: false)
    |> Enum.each(&destroy(&1, action, opts))
  end

  defp destroy(record, action, opts) do
    record
    |> Ash.Changeset.for_destroy(action, %{}, opts)
    |> Ash.destroy!(authorize?: false)
  end
end
