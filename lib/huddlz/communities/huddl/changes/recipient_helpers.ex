defmodule Huddlz.Communities.Huddl.Changes.RecipientHelpers do
  @moduledoc """
  Tiny shared helpers for resolving notification recipient sets from
  huddl-related Ash actions. Lifted out of inline change-module code
  once we had a second consumer.
  """

  require Ash.Query

  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.GroupMember
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.Changes.SeriesRsvpTarget
  alias Huddlz.Communities.Huddl.RecurrenceHelper
  alias Huddlz.Notifications.HuddlAccess

  @doc """
  Returns the user_ids of every RSVP and waitlist spot on the given huddl,
  optionally excluding the actor. Reads with `authorize?: false` because callers
  are running inside an Ash action and the candidate set is system-
  determined, not actor-determined.

  Holding a row is not the same as being able to open the huddl.
  `Huddlz.Notifications.deliver/3` drops anyone who cannot, so callers
  need not check, with one exception: see `readers/2`.
  """
  @spec rsvp_user_ids(Ecto.UUID.t(), keyword()) :: [Ecto.UUID.t()]
  def rsvp_user_ids(huddl_id, opts \\ []) do
    actor_id = Keyword.get(opts, :exclude)

    [huddl_id]
    |> Communities.list_huddl_notification_recipients!(authorize?: false)
    |> Enum.map(& &1.user_id)
    |> Enum.uniq()
    |> Enum.reject(&(&1 == actor_id))
  end

  @doc "The user_ids of everyone going to the huddl: an RSVP, not a waitlist spot."
  @spec going_user_ids(Ecto.UUID.t()) :: [Ecto.UUID.t()]
  def going_user_ids(huddl_id) do
    for spot <- Communities.list_huddl_notification_recipients!([huddl_id], authorize?: false),
        is_nil(spot.waitlisted_at),
        do: spot.user_id
  end

  @doc "The members of the huddl's group who hear about it: not whoever made it, nor anyone who blocked them."
  @spec members_to_tell(Huddl.t()) :: [User.t()]
  def members_to_tell(huddl) do
    %{organizer_blocks: blocks} = Ash.load!(huddl, :organizer_blocks, authorize?: false)
    left_out = [huddl.creator_id | Enum.map(blocks, & &1.blocker_id)]

    GroupMember
    |> Ash.Query.filter(group_id == ^huddl.group_id and user_id not in ^left_out)
    |> Ash.Query.load(:user)
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.user)
  end

  @doc """
  The huddl and its group, to say what a notification is about. Loading it from
  another record instead finds only a huddl that visitors can open.
  """
  @spec huddl!(Ecto.UUID.t()) :: Huddl.t()
  def huddl!(huddl_id) do
    Ash.get!(Huddl, huddl_id,
      action: :read_for_group_lifecycle,
      load: [:group],
      authorize?: false
    )
  end

  @doc """
  Narrows `user_ids` to the people who can open the huddl as it stands now.

  For a notification about a change that itself widens who can read the huddl:
  a cancelled huddl stays readable by everyone with RSVP history, so who could
  see it has to be settled before it is cancelled.
  """
  @spec readers([Ecto.UUID.t()], Ecto.UUID.t()) :: [Ecto.UUID.t()]
  def readers(user_ids, huddl_id) do
    user_ids |> HuddlAccess.readable_pairs([huddl_id]) |> Enum.map(&elem(&1, 0))
  end

  @doc """
  Returns the next summary target and upcoming calendar huddlz for each person
  with an RSVP or waitlist entry on the source
  occurrence or any later occurrence in its recurring series.

  Choosing targets per recipient keeps a whole-series summary useful for
  people who attend different dates and ensures the link points to a huddl
  they can still access after reconciliation. Only dates that are still on and
  that the person can open count: someone left with none gets no target.
  """
  @spec series_rsvp_targets(Huddl.t(), keyword()) :: [SeriesRsvpTarget.t()]
  def series_rsvp_targets(%Huddl{} = source, opts \\ []) do
    actor_id = Keyword.get(opts, :exclude)
    huddlz = [source | RecurrenceHelper.future_instances(source)]
    huddlz_by_id = Map.new(huddlz, &{&1.id, &1})
    huddl_ids = Map.keys(huddlz_by_id)

    attendances_by_user =
      huddl_ids
      |> Communities.list_huddl_notification_recipients!(authorize?: false)
      |> Enum.reject(&(&1.user_id == actor_id))
      |> live_attendances(huddlz_by_id)
      |> Enum.group_by(& &1.user_id)

    readable = HuddlAccess.readable_pairs(Map.keys(attendances_by_user), huddl_ids)

    for {user_id, spots} <- attendances_by_user,
        attendances = Enum.filter(spots, &MapSet.member?(readable, {user_id, &1.huddl_id})),
        attendances != [] do
      targets =
        attendances
        |> Enum.map(&Map.fetch!(huddlz_by_id, &1.huddl_id))
        |> Enum.sort_by(& &1.starts_at, DateTime)

      now = DateTime.utc_now()

      calendar_huddlz =
        attendances
        |> Enum.filter(&is_nil(&1.waitlisted_at))
        |> Enum.map(&Map.fetch!(huddlz_by_id, &1.huddl_id))
        |> Enum.filter(
          &(Huddl.published?(&1) and not Huddl.cancelled?(&1) and
              DateTime.compare(&1.starts_at, now) == :gt)
        )
        |> Enum.sort_by(& &1.starts_at, DateTime)

      %SeriesRsvpTarget{
        user_id: user_id,
        next_huddl: hd(targets),
        calendar_huddlz: calendar_huddlz
      }
    end
  end

  # A cancelled date has had its own notice and is not part of what the series
  # now is. It is also readable again through RSVP history by someone who had
  # lost access to it, so it must not be what puts them on the list.
  defp live_attendances(attendances, huddlz_by_id) do
    Enum.reject(attendances, &Huddl.cancelled?(Map.fetch!(huddlz_by_id, &1.huddl_id)))
  end

  @doc """
  Returns the user_ids of every owner and organizer of the given group,
  deduplicated, optionally excluding the actor. Used by the E1/E2 RSVP
  fanout notifiers.
  """
  @spec group_organizer_user_ids(Ecto.UUID.t(), keyword()) :: [Ecto.UUID.t()]
  def group_organizer_user_ids(group_id, opts \\ []) do
    actor_id = Keyword.get(opts, :exclude)

    GroupMember
    |> Ash.Query.filter(group_id == ^group_id and role in [:owner, :organizer])
    |> Ash.Query.select([:user_id])
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.user_id)
    |> Enum.uniq()
    |> Enum.reject(&(&1 == actor_id))
  end

  @doc """
  Pull the actor id out of an Ash.Changeset's private context. Returns
  `nil` when no actor is present (e.g. system-driven actions).
  """
  @spec actor_id(Ash.Changeset.t()) :: Ecto.UUID.t() | nil
  def actor_id(changeset) do
    case actor(changeset) do
      %{id: id} -> id
      _ -> nil
    end
  end

  @doc """
  Pull the actor out of an Ash.Changeset's private context. Returns
  `nil` when no actor is present (e.g. system-driven actions).
  """
  @spec actor(Ash.Changeset.t()) :: struct() | nil
  def actor(changeset) do
    changeset.context[:private][:actor]
  end
end
