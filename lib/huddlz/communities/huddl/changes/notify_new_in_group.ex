defmodule Huddlz.Communities.Huddl.Changes.NotifyNewInGroup do
  @moduledoc """
  Tells a group's members about a new huddl (C1, `huddl_new`), once it is
  published. Everyone hears except the person who published it, the person who
  created it and anyone who has blocked them.

  A series is announced once, by its first huddl, which says that it repeats.
  Its generated dates never announce themselves: dates added to a series later
  share one message, sent by `announce_more_dates/2`, and so do the dates of a
  drafted series that is published as a whole (see `PublishSeries`).
  """

  use Ash.Resource.Change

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
    |> Enum.filter(&(Huddl.published?(&1) and DateTime.after?(&1.ends_at, DateTime.utc_now())))
    |> Enum.sort_by(& &1.starts_at, DateTime)
    |> case do
      [first | _] = added -> announce(first, actor && actor.id, %{"more_dates" => length(added)})
      [] -> :ok
    end
  end

  @doc "Tells the group about a drafted series that `actor` published as a whole, by its `first` huddl."
  @spec announce_series(Huddl.t(), Huddlz.Accounts.User.t() | nil) :: :ok | {:error, term()}
  def announce_series(first, actor),
    do: announce(first, actor && actor.id, series_payload(first))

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
    changeset.context[:lifecycle_transition] == :published and
      not Map.has_key?(changeset.context, :whole_series?)
  end

  # A drafted date published on its own is announced as itself, so here only a
  # series that is published as it is created is announced as one.
  defp repeats(%{action_type: :create} = changeset, huddl) do
    if Ash.Changeset.get_argument(changeset, :is_recurring),
      do: series_payload(huddl),
      else: %{}
  end

  defp repeats(_changeset, _huddl), do: %{}

  defp series_payload(huddl) do
    %{huddl_template: series} = Ash.load!(huddl, :huddl_template, authorize?: false)
    Payload.series(series)
  end

  defp announce(huddl, actor_id, details) do
    huddl = Ash.load!(huddl, [:group], authorize?: false)

    user_ids = Enum.map(RecipientHelpers.members_to_tell(huddl), & &1.id) -- [actor_id]

    Notifications.deliver_many(
      user_ids,
      :huddl_new,
      Map.merge(Payload.announcement(huddl), details)
    )
  end
end
