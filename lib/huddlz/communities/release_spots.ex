defmodule Huddlz.Communities.ReleaseSpots do
  @moduledoc """
  Releases a person's upcoming RSVP and waitlist spots: all of them on
  suspension or account deletion, and the ones on a group's members-only
  huddlz when their membership of it ends. The ordinary `:cancel_rsvp` action
  records who released each spot and when. When a confirmed seat opens, the
  next person on the waitlist gets the seat and a notification.

  Runs inside the caller's transaction, one huddl at a time under the same
  row lock `:rsvp` and `:cancel_rsvp` take, so concurrent RSVP attempts
  cannot overbook the freed seat.

  ## Transaction lock order

  | Action | Locks and writes in acquisition order |
  | --- | --- |
  | Leave | Delete own membership → close reminder (first insert references group) → affected huddlz by ID → released and promoted spots |
  | Remove member | Group → membership → removal notice → close reminder → affected huddlz by ID → released and promoted spots |
  | Change role | Group → membership → role change and notice |
  | RSVP or join waitlist | Shared account lifecycle lock → group → membership key share if members-only → huddl → spot |
  | Cancel RSVP | Group → huddl → departing spot → promotion if a seat opens |
  | Promote during release | Already-held huddl → next waitlisted spot → promotion notice |
  | Make a huddl members only | Active group → affected attendee memberships by ID for key share → huddl → cancel non-member spots → promote members |
  | Edit all dates | Check series membership → active group `FOR NO KEY UPDATE` → reread source series and select source and all same-group series date IDs → when propagating members-only attendance, lock affected memberships by ID for key share → those huddlz `FOR UPDATE` by ID → update source → load and update its group’s template → reconcile later dates in that group → record source and scheduled starts |
  | Archive group | Group for update → archive and notify members |
  | Delete group permanently | Group for update → memberships by ID → huddlz by ID → cascade and notify members |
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

  An ordinary first-time leave still writes its reminder after deleting the
  membership. The group reference can contend with a concurrent permanent
  deletion. Account deletion reserves its joined groups before this step.
  """

  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.Group
  alias Huddlz.Communities.GroupMember
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.Changes.LockedHuddl
  alias Huddlz.Communities.HuddlAttendee
  alias Huddlz.Communities.WaitlistPromotion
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
    # moment. The group's row is not locked: a leave takes no lock on its
    # group. What settles this against the person's own RSVP is the
    # membership row (`SpotLocks`): an RSVP in flight held it, so this ran
    # only after that RSVP committed, and one that comes now finds it gone.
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
  Release non-members' spots after a huddl becomes private. The edit holds
  the group, attendees' memberships and the huddl. Remove every ineligible
  spot before filling seats so only members move up the waitlist.
  """
  @spec release_non_members(Huddl.t(), keyword()) :: :ok
  def release_non_members(huddl, opts) do
    if upcoming?(huddl) do
      members = from m in GroupMember, where: m.group_id == ^huddl.group_id, select: m.user_id

      spots =
        Repo.all(
          from a in HuddlAttendee,
            where: a.huddl_id == ^huddl.id and a.user_id not in subquery(members)
        )

      Enum.each(spots, &cancel_spot(&1, opts))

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
    |> Ash.Query.select([:id, :is_public])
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
