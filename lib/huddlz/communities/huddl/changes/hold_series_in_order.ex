defmodule Huddlz.Communities.Huddl.Changes.HoldSeriesInOrder do
  @moduledoc """
  The update checks whether the source belongs to a series of its group.
  A one-off takes the single-date update path. For a series edit,
  `RequireActiveGroup` first locks that group with `FOR NO KEY UPDATE`.
  Under that lock, reread the source's series and collect the source and
  every date in the same group with that template, including earlier dates.
  `LockedHuddl.hold_in_order/1` locks the selected huddl rows by ascending
  ID with `FOR UPDATE`, the same order used when releasing spots.

  The update then writes the source, loads its group-scoped template, updates
  the schedule and reconciles later dates in that group. It then records the
  source and scheduled starts in `huddl_series_dates`. Run this change before
  any change that locks the source individually.
  """

  use Ash.Resource.Change

  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.Changes.LockedHuddl

  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      if Ash.Changeset.get_argument(changeset, :edit_type) == "all", do: hold(changeset)
      changeset
    end)
  end

  defp hold(%{data: %{id: id, group_id: group_id}}) do
    series = current_series(id)

    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(group_id == ^group_id and (id == ^id or huddl_template_id in ^series))
    |> LockedHuddl.hold_in_order()
  end

  defp current_series(id) do
    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(id == ^id and in_series)
    |> Ash.Query.select(:huddl_template_id)
    |> Ash.read_one!(authorize?: false)
    |> case do
      nil -> []
      huddl -> List.wrap(huddl.huddl_template_id)
    end
  end
end
