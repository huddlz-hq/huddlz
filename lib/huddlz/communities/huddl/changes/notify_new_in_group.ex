defmodule Huddlz.Communities.Huddl.Changes.NotifyNewInGroup do
  @moduledoc """
  Tells a group's members about a new huddl (C1, `huddl_new`), once it is
  published. Everyone hears except the person who published it and the person
  who created it.

  A series is announced once, by its first huddl, which says that it repeats.
  Its generated dates never announce themselves: dates added to a series later
  share one message, sent by `announce_more_dates/2`.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Huddlz.Communities.GroupMember
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.Changes.RecipientHelpers
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Payload

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, &notify/2)
  end

  @doc "Tells the group about the dates `actor` added to a series, linking to the first of them."
  @spec announce_more_dates([Huddl.t()], Huddlz.Accounts.User.t() | nil) :: :ok | {:error, term()}
  def announce_more_dates(huddlz, actor) do
    huddlz
    |> Enum.filter(&(Huddl.published?(&1) and DateTime.after?(&1.starts_at, DateTime.utc_now())))
    |> Enum.sort_by(& &1.starts_at, DateTime)
    |> case do
      [first | _] = added -> announce(first, actor && actor.id, %{"more_dates" => length(added)})
      [] -> :ok
    end
  end

  defp notify(changeset, huddl) do
    actor_id = RecipientHelpers.actor_id(changeset)

    if actor_id && notification_due?(changeset, huddl) do
      with :ok <- announce(huddl, actor_id, repeats(changeset, huddl)), do: {:ok, huddl}
    else
      {:ok, huddl}
    end
  end

  defp notification_due?(%{action_type: :create} = changeset, huddl) do
    Huddl.published?(huddl) and
      is_nil(Ash.Changeset.get_argument(changeset, :series_template_id))
  end

  defp notification_due?(changeset, _huddl) do
    changeset.context[:lifecycle_transition] == :published
  end

  # Drafted dates of a series are published one at a time, so only a series
  # that is published as it is created is announced as one.
  defp repeats(%{action_type: :create} = changeset, huddl) do
    if Ash.Changeset.get_argument(changeset, :is_recurring) do
      %{huddl_template: series} = Ash.load!(huddl, :huddl_template, authorize?: false)
      Payload.series(series)
    else
      %{}
    end
  end

  defp repeats(_changeset, _huddl), do: %{}

  defp announce(huddl, actor_id, details) do
    huddl = Ash.load!(huddl, [:group], authorize?: false)

    user_ids =
      GroupMember
      |> Ash.Query.filter(group_id == ^huddl.group_id)
      |> Ash.Query.select([:user_id])
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.user_id)
      |> Enum.uniq()
      |> Enum.reject(&(&1 in [actor_id, huddl.creator_id]))

    payload =
      huddl
      |> Payload.huddl([:starts_at, :ends_at, :time_zone, :event_type, :physical_location])
      |> Map.merge(details)

    Notifications.deliver_many(user_ids, :huddl_new, payload)
  end
end
