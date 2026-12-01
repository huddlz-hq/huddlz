defmodule Huddlz.Accounts.User.Changes.DeleteAccount do
  @moduledoc """
  Everything a person's own account deletion sets in motion.

  The row stays so that records which must keep an author (a huddl's
  creator, a past attendance, an audit version) still point somewhere, but
  nothing personal remains on it: the email becomes an unreachable
  placeholder, the name reads "Deleted member", and the password, home
  location, pending email change and preferences are cleared. The person
  can register again later with the same address.

  Inside the transaction: every stored token is revoked, API keys are
  destroyed, profile pictures are removed, upcoming RSVP and waitlist spots
  are released, and the person leaves every group they do not own. Groups
  they own are archived, so members keep read-only history; archiving needs
  no upcoming huddlz, so those are cancelled first and their attendees told.

  Everything a nested write records is attributed to the person through
  `Huddlz.Audit.nested_opts/2`.
  """

  use Ash.Resource.Change

  alias Huddlz.Accounts.{ApiKey, ProfilePicture, Token, User}
  alias Huddlz.Communities.{Group, GroupInvitation, GroupLock, GroupMember, Huddl, ReleaseSpots}
  alias Huddlz.Communities.Huddl.Changes.LockedHuddl
  alias Huddlz.Notifications.Notification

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
      confirmation_destination: nil,
      home_location: nil,
      home_latitude: nil,
      home_longitude: nil,
      home_time_zone: nil,
      notification_preferences: %{},
      deleted_at: DateTime.utc_now()
    })
    |> Ash.Changeset.before_action(&cut_ties/1)
  end

  # Before the account's own row is written, not after. That write changes
  # the email, which the database treats as changing the row's key, so from
  # then on every row that points at the account waits for it: a notice to
  # this person about a huddl someone else is editing, say. Written last, it
  # is asked for when nothing is left to wait for.
  defp cut_ties(%{data: %User{} = user} = changeset) do
    opts = Huddlz.Audit.nested_opts(changeset)

    owned_groups = hold_in_order(user)
    revoke_tokens(user)
    destroy_api_keys(user, opts)
    remove_profile_pictures(user, opts)
    destroy_notifications(user)
    destroy_invitations(user, changeset.data.email, opts)

    # Owned groups close first: their huddlz are cancelled, so no one is
    # given a seat at a huddl that is cancelled in the same breath.
    archive_owned_groups(owned_groups, opts)
    leave_groups(user, opts)
    ReleaseSpots.release_upcoming(user, opts)
    changeset
  end

  defp revoke_tokens(user) do
    subject = AshAuthentication.user_to_subject(user)

    %{status: :success} =
      Token
      |> Ash.bulk_update(:revoke_all_stored_for_subject, %{subject: subject},
        authorize?: false,
        strategy: [:atomic, :atomic_batches, :stream],
        return_errors?: true,
        stop_on_error?: true
      )

    :ok
  end

  defp destroy_api_keys(user, opts) do
    ApiKey
    |> Ash.Query.filter(user_id == ^user.id)
    |> Ash.read!(authorize?: false)
    |> Enum.each(fn key ->
      key
      |> Ash.Changeset.for_destroy(:destroy, %{}, opts)
      |> Ash.destroy!(authorize?: false)
    end)
  end

  defp remove_profile_pictures(user, opts) do
    ProfilePicture
    |> Ash.Query.filter(user_id == ^user.id and is_nil(deleted_at))
    |> Ash.read!(authorize?: false)
    |> Enum.each(fn picture ->
      picture
      |> Ash.Changeset.for_update(:soft_delete, %{}, opts)
      |> Ash.update!(authorize?: false)
    end)
  end

  defp destroy_notifications(user) do
    %{status: :success} =
      Notification
      |> Ash.Query.filter(user_id == ^user.id)
      |> Ash.bulk_destroy(:destroy, %{},
        authorize?: false,
        strategy: [:atomic, :atomic_batches, :stream],
        return_errors?: true,
        stop_on_error?: true
      )

    :ok
  end

  defp destroy_invitations(user, original_email, opts) do
    GroupInvitation
    |> Ash.Query.filter(invitee_id == ^user.id or email == ^original_email)
    |> Ash.read!(authorize?: false)
    |> Enum.each(fn invitation ->
      invitation
      |> Ash.Changeset.for_destroy(:destroy, %{}, opts)
      |> Ash.destroy!(authorize?: false)
    end)
  end

  # The steps below reach the groups this person owns, their memberships and
  # many huddlz, a group at a time. Their rows are locked here first, in the
  # order every other change takes them: groups, then memberships, then
  # huddlz by id. Nothing new can join them meanwhile: the account is locked
  # against the person's own RSVPs, and each owned group against new huddlz.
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
          else: GroupLock.for_departure(group.id)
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

        group
        |> Ash.Changeset.for_destroy(:archive, %{}, opts)
        |> Ash.destroy!(authorize?: false)
      end
    end)
  end

  defp destroy_draft_huddlz(group, opts) do
    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle, %{}, authorize?: false)
    |> Ash.Query.filter(group_id == ^group.id and not published)
    |> Ash.read!()
    |> Enum.each(fn huddl ->
      huddl
      |> Ash.Changeset.for_destroy(:destroy_for_account_deletion, %{}, opts)
      |> Ash.destroy!(authorize?: false)
    end)
  end

  defp cancel_upcoming_huddlz(group, opts) do
    Huddl
    |> Ash.Query.for_read(:archive_blockers, %{}, authorize?: false)
    |> Ash.Query.filter(group_id == ^group.id)
    |> Ash.read!()
    |> Enum.each(fn huddl ->
      huddl
      |> Ash.Changeset.for_update(:cancel, %{cancellation_reason: @cancellation_reason}, opts)
      |> Ash.update!(authorize?: false)
    end)
  end

  defp leave_groups(user, opts) do
    GroupMember
    |> Ash.Query.filter(user_id == ^user.id and role != :owner)
    |> Ash.Query.sort(group_id: :asc)
    |> Ash.read!(authorize?: false)
    |> Enum.each(fn membership ->
      membership
      |> Ash.Changeset.for_destroy(:leave_group, %{}, opts)
      |> Ash.destroy!(authorize?: false)
    end)
  end
end
