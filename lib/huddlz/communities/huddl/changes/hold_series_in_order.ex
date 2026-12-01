defmodule Huddlz.Communities.Huddl.Changes.HoldSeriesInOrder do
  @moduledoc """
  An "edit all" goes on to update, cancel or delete the other dates of its
  series. Their rows are locked here, with this one, in id order, before any
  of them is touched (`LockedHuddl.hold_in_order/1`). A leave or an account
  release working through the same huddlz at the same moment takes them in
  that order too, so neither holds a date the other is waiting for.

  Use after `RequireActiveGroup`, and ahead of every change that locks the
  huddl being edited.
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

  defp hold(%{data: %{id: id}} = changeset) do
    series =
      case Ash.Changeset.fetch_change(changeset, :huddl_template_id) do
        {:ok, template_id} -> List.wrap(template_id)
        :error -> current_series(id)
      end

    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(id == ^id or huddl_template_id in ^series)
    |> LockedHuddl.hold_in_order()
  end

  # An earlier edit may have committed since the caller loaded the huddl.
  # RequireActiveGroup serializes changes to its series from this read onward.
  defp current_series(id) do
    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select(:huddl_template_id)
    |> Ash.read_one!(authorize?: false)
    |> case do
      nil -> []
      huddl -> List.wrap(huddl.huddl_template_id)
    end
  end
end
