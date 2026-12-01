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
      if Ash.Changeset.get_argument(changeset, :edit_type) == "all", do: hold(changeset.data)
      changeset
    end)
  end

  defp hold(%Huddl{huddl_template_id: nil}), do: :ok

  defp hold(%Huddl{id: id, huddl_template_id: template_id}) do
    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(id == ^id or huddl_template_id == ^template_id)
    |> LockedHuddl.hold_in_order()
  end
end
