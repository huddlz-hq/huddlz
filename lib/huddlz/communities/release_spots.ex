defmodule Huddlz.Communities.ReleaseSpots do
  @moduledoc """
  Releases a person's upcoming RSVP and waitlist spots: all of them on
  suspension or account deletion, and the ones on a group's members-only
  huddlz when their membership ends or a huddl or its group becomes private.
  The ordinary `:cancel_rsvp` action records who released each spot and when.
  When a confirmed seat opens, the next person on the waitlist gets the seat
  and a notification. Someone who loses a spot because a huddl or its group
  became private is told so.

  Runs inside the caller's transaction, one huddl at a time under the same
  row lock `:rsvp` and `:cancel_rsvp` take, so concurrent RSVP attempts
  cannot overbook the freed seat.

  ## Transaction lock order

  | Action | Locks and writes in acquisition order |
  | --- | --- |
  | Leave | Shared account lifecycle lock → group key share → lock own membership, check its current role and delete it → close reminder → affected huddlz by ID → released and promoted spots |
  | Remove member | Group → membership → removal notice → close reminder → affected huddlz by ID → released and promoted spots |
  | Change role | Group → membership → role change and notice |
  | RSVP or join waitlist | Shared account lifecycle lock → group → membership key share if members-only → huddl → spot |
  | Cancel RSVP | Group → huddl → departing spot → promotion if a seat opens |
  | Promote during release | Already-held huddl → next waitlisted spot → promotion notice |
  | Make a huddl members only | Active group → affected attendee memberships by ID for key share → huddl → cancel non-member spots → promote members |
  | Make a group private | Actor’s shared lifecycle lock → active group for no key update → verify public visibility and update group → affected attendee memberships by ID for key share → upcoming huddlz by ID for update → cancel non-member spots and promote members |
  | Edit all dates | Check series membership → active group `FOR NO KEY UPDATE` → reread source series and select source and all same-group series date IDs → when propagating members-only attendance, lock affected memberships by ID for key share → those huddlz `FOR UPDATE` by ID → update source → load and update its group’s template → reconcile later dates in that group → record source and scheduled starts |
  | Archive group | Actor’s shared lifecycle lock → group for update → archive and notify members |
  | Delete group permanently | Actor’s shared lifecycle lock → group for update → memberships by ID → huddlz by ID → cascade and notify members |
  | Invite by account or email | Look up the addressed account ID → inviter and candidate account rows `FOR SHARE` by ID → active group → resolve the confirmed recipient → expire matching expired pending invitations → insert invitation |
  | Claim invitation | Actor’s shared lifecycle lock → actor and original inviter `FOR SHARE` by ID → active group → pending invitation `FOR UPDATE` → record link opening and, if confirmed, lock any pending invitation already bound to the account and reconcile the offers |
  | Accept invitation | Shared participant lifecycle locks → actor account `FOR SHARE` → active group → pending invitation `FOR UPDATE` → accept and grant membership if needed |
  | Decline, revoke or expire invitation | Actor account `FOR SHARE` when present → pending invitation `FOR UPDATE` → status update |
  | Deliver invitation to account | Recipient and original inviter `FOR SHARE` by ID → group `FOR NO KEY UPDATE` → invitation `FOR UPDATE` → when binding, lock any existing bound pending invitation, reconcile offers and announce when eligible |
  | Join or add member | Shared participant lifecycle locks → active group → insert membership |
  | Create group | Creator’s shared lifecycle lock → insert group → insert owner membership |
  | Transfer ownership | Shared lifecycle locks for actor and both owners → update group → demote previous owner if present → promote new owner |
  | Suspend | Target’s exclusive and administrator’s shared lifecycle locks in key order → target account and administrator reference → tokens and API keys → occupied huddlz by ID → spots |
  | Create or replace profile picture | Shared account lifecycle lock → insert picture → on replacement, retire previous pictures |
  | Create API key | Actor’s shared lifecycle lock → insert key |
  | Delete account | Exclusive lifecycle lock → account for no key update → owned and joined groups by ID → own memberships by ID → affected huddlz by ID → tokens, keys, pictures, notifications and invitations → archive owned groups, leave other groups and release remaining spots → anonymize account |

  Lifecycle locks are transaction-scoped advisory locks, acquired in key order.
  Group activity takes `FOR NO KEY UPDATE`. Account deletion takes that mode
  on joined groups and `FOR UPDATE` on owned groups. Its account row stays
  at `FOR NO KEY UPDATE` through anonymization. The partial unique index on
  the required email keeps references to the account ID compatible with that write.

  Leaving takes a key-share lock on the group before removing the membership.
  This reserves the group reference for the reminder while allowing unrelated
  members to leave or change roles.
  """

  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.Group
  alias Huddlz.Communities.GroupMember
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.Changes.LockedHuddl
  alias Huddlz.Communities.HuddlAttendee
  alias Huddlz.Communities.WaitlistPromotion
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Payload
  alias Huddlz.Repo

  import Ecto.Query, only: [from: 2]
  require Ash.Query

  @doc """
  Release every upcoming spot held by `user`. `opts` are the nested action
  options (actor, audit metadata) the released rows are recorded with.
  Returns the released rows.
  """
  @spec release_upcoming(User.t(), keyword()) :: [HuddlAttendee.t()]
  def release_upcoming(%User{id: user_id} = user, opts) do
    # Read the huddlz themselves, without the visibility filter: a query that
    # reaches them through the attendee rows would only find public ones. A
    # cancelled huddl has no seat to hand on, so its spots stay as history.
    # Taken in id order, as every path that holds several huddlz takes them
    # (`LockedHuddl.hold_in_order/1`).
    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(
      ends_at > now() and not cancelled and exists(attendees, user_id == ^user_id)
    )
    |> Ash.Query.select(:id)
    |> Ash.Query.sort(id: :asc)
    |> Ash.read!(authorize?: false)
    |> Enum.flat_map(fn huddl ->
      release_for_huddl(huddl.id, user, opts, &fetch_upcoming/1)
    end)
  end

  @doc """
  Release the spots `user` holds on the group's upcoming huddlz that only
  members can go to, drafts included. Call it once their membership is gone.
  A spot on a huddl open to everyone stays: an RSVP there never needed the
  membership. Returns the released rows.
  """
  @spec release_members_only_in_group(User.t(), Ecto.UUID.t(), keyword()) :: [HuddlAttendee.t()]
  def release_members_only_in_group(%User{id: user_id} = user, group_id, opts) do
    # The group's own visibility is read once, so every spot is judged by the
    # same answer even if the group is being opened or closed at the same
    # moment. The membership row orders the departure against the person's
    # own RSVP: an earlier RSVP is released, and a later one finds it gone.
    case group_visibility(group_id) do
      nil ->
        []

      %Group{is_public: group_public?} ->
        Huddl
        |> Ash.Query.for_read(:read_for_group_lifecycle)
        |> Ash.Query.filter(
          group_id == ^group_id and ends_at > now() and not cancelled and
            exists(attendees, user_id == ^user_id)
        )
        |> Ash.Query.select(:id)
        |> Ash.Query.sort(id: :asc)
        |> Ash.read!(authorize?: false)
        |> Enum.flat_map(fn huddl ->
          release_for_huddl(huddl.id, user, opts, &fetch_members_only(&1, group_public?))
        end)
    end
  end

  @doc """
  Register the release only for a public-to-private write. RequireActiveGroup
  holds the group here, so a stale edit cannot repeat an earlier release.
  The people losing a spot are told the group's name from before the write.
  """
  def when_group_becomes_private(changeset, _context) do
    case group_visibility(changeset.data.id) do
      %Group{is_public: true, name: name} ->
        Ash.Changeset.after_action(changeset, &release_group_spots(&1, &2, name))

      _already_private ->
        changeset
    end
  end

  defp release_group_spots(changeset, group, known_name) do
    ids =
      Huddl
      |> Ash.Query.for_read(:read_for_group_lifecycle)
      |> Ash.Query.filter(
        group_id == ^group.id and ends_at > now() and not cancelled and exists(attendees, true)
      )
      |> Ash.Query.select(:id)
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.id)

    hold_attendee_memberships(group.id, ids)
    opts = Huddlz.Audit.nested_opts(changeset, %{automatic?: true})
    known_group = %{group | name: known_name}

    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.sort(id: :asc)
    |> Ash.Query.lock("FOR UPDATE")
    |> Ash.read!(authorize?: false)
    |> Enum.each(&release_non_members(&1, opts, notice(%{&1 | group: known_group})))

    {:ok, group}
  end

  @doc "Reserve attendees' memberships before locking any huddl whose attendance is changing."
  def hold_attendee_memberships(_group_id, []), do: :ok

  def hold_attendee_memberships(group_id, huddl_ids) do
    GroupMember
    |> Ash.Query.filter(group_id == ^group_id and exists(user.rsvps, huddl_id in ^huddl_ids))
    |> Ash.Query.select(:id)
    |> Ash.Query.sort(id: :asc)
    |> Ash.Query.lock("FOR KEY SHARE")
    |> Ash.read!(authorize?: false)
  end

  @doc """
  Register the release for an edit that makes a huddl members only, ahead of
  anything else the edit does with its spots. The people losing one are told
  about the huddl as it is stored here, before the write: the last they could
  read, even when the edit began from an older copy.

  When one date closes the notice says when it was. When the whole series
  does it doesn't, so dates with the same title share one notice.
  """
  def when_huddl_becomes_private(changeset, _context) do
    details = if whole_series?(changeset), do: [], else: [:starts_at, :time_zone]

    before =
      Ash.get!(Huddl, changeset.data.id,
        action: :read_for_group_lifecycle,
        load: :group,
        authorize?: false
      )

    notice = if before.group.is_public, do: notice(before, details)
    Ash.Changeset.after_action(changeset, &release_huddl_spots(&1, &2, notice), prepend?: true)
  end

  defp release_huddl_spots(changeset, huddl, notice) do
    release_non_members(
      huddl,
      Huddlz.Audit.nested_opts(changeset, %{automatic?: true}),
      notice
    )

    {:ok, huddl}
  end

  # What people losing a spot are told about a huddl in a public group. Nothing
  # if they couldn't open it before either: a spot can outlive a membership.
  defp notice(huddl, details \\ []) do
    if Huddl.published?(huddl) and not huddl.is_private,
      do: Payload.closed_huddl(huddl, details)
  end

  defp whole_series?(changeset) do
    Ash.Changeset.get_argument(changeset, :edit_type) == "all" or
      Ash.Changeset.get_argument(changeset, :suppress_update_notification) == true
  end

  # The caller holds the group, attendees' memberships and the huddl. Every
  # ineligible spot goes before seats are filled, so only members move up the
  # waitlist.
  defp release_non_members(huddl, opts, notice) do
    if upcoming?(huddl) do
      members = from m in GroupMember, where: m.group_id == ^huddl.group_id, select: m.user_id

      spots =
        Repo.all(
          from a in HuddlAttendee,
            where: a.huddl_id == ^huddl.id and a.user_id not in subquery(members)
        )

      Enum.each(spots, &cancel_spot(&1, opts))

      if notice,
        do: Notifications.deliver_many(Enum.map(spots, & &1.user_id), :spot_released, notice)

      if Enum.any?(spots, &is_nil(&1.waitlisted_at)) do
        WaitlistPromotion.fill_open_seats(huddl, opts)
      end
    end

    :ok
  end

  defp cancel_spot(attendee, opts) do
    attendee
    |> Ash.Changeset.for_destroy(:cancel_rsvp, %{}, opts)
    |> Ash.destroy!(authorize?: false)
  end

  defp group_visibility(group_id) do
    Group
    |> Ash.Query.for_read(:read_with_archived, %{}, authorize?: false)
    |> Ash.Query.filter(id == ^group_id)
    |> Ash.Query.select([:id, :name, :is_public])
    |> Ash.read_one!()
  end

  # The huddlz were chosen before their rows were locked, and a cancellation
  # or an edit may have committed in between. What was chosen is checked again
  # on the locked row: a cancelled or ended huddl has no seat to hand on, and
  # a huddl since opened to everyone no longer needs the membership.
  defp fetch_upcoming(huddl_id) do
    with {:ok, %Huddl{} = huddl} <- LockedHuddl.fetch(huddl_id) do
      if upcoming?(huddl), do: {:ok, huddl}, else: {:ok, nil}
    end
  end

  defp fetch_members_only(huddl_id, group_public?) do
    with {:ok, %Huddl{} = huddl} <- LockedHuddl.fetch(huddl_id) do
      if upcoming?(huddl) and members_only?(huddl, group_public?),
        do: {:ok, huddl},
        else: {:ok, nil}
    end
  end

  defp upcoming?(%Huddl{cancelled_at: nil, ends_at: ends_at}),
    do: DateTime.after?(ends_at, DateTime.utc_now())

  defp upcoming?(_huddl), do: false

  defp members_only?(%Huddl{is_private: false}, true), do: false
  defp members_only?(_huddl, _group_public?), do: true

  defp release_for_huddl(huddl_id, user, opts, fetch) do
    case fetch.(huddl_id) do
      {:ok, %Huddl{}} ->
        # A cancellation may have promoted or removed this person's spot
        # since enumeration. Decide what to release under the huddl lock.
        huddl_id
        |> Communities.check_user_rsvp!(actor: user, authorize?: false)
        |> Enum.map(&release(&1, opts))

      _gone ->
        []
    end
  end

  defp release(attendee, opts) do
    cancel_spot(attendee, opts)

    if is_nil(attendee.waitlisted_at), do: fill_seat(attendee.huddl_id, opts)
    attendee
  end

  defp fill_seat(huddl_id, opts) do
    with {:ok, %Huddl{} = huddl} <- LockedHuddl.fetch(huddl_id, :at_capacity) do
      user_ids = WaitlistPromotion.fill_released_seat(huddl, opts)
      WaitlistPromotion.notify(huddl, user_ids)
    end
  end
end
