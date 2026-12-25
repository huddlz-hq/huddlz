defmodule Huddlz.Communities.GroupLock do
  @moduledoc """
  Locks a group for closure or for an account's departure. Both locks precede
  membership and huddl locks. Departures serialize with roster changes while
  allowing other members' reminders to reference the group.
  """

  alias Huddlz.Communities.Group

  require Ash.Query

  @doc """
  Locks the group's row until the transaction ends and returns it as it now
  stands, archived or not; `nil` when the group is gone.
  """
  @spec take(Ecto.UUID.t()) :: Group.t() | nil
  def take(group_id), do: take(group_id, "FOR UPDATE")

  @doc """
  Holds the group for a change to its roster or huddlz, or for an account's
  departure. Strong enough to order those against archiving and against each
  other, and no stronger: a row that merely points at the group (a reminder
  closed when someone leaves, a notification) takes a key-share lock, which
  this leaves free. Under `FOR UPDATE` such a write waited on this lock while
  the change holding it went on to wait for the row that writer held.
  """
  def hold(group_id), do: take(group_id, "FOR NO KEY UPDATE")

  @doc "Hold the group for a membership's reminder, including when the group is archived."
  def reserve_for_leave(changeset, _context) do
    case take(changeset.data.group_id, "FOR KEY SHARE") do
      nil -> Ash.Changeset.add_error(changeset, "This group is no longer available.")
      %Group{} -> changeset
    end
  end

  defp take(group_id, strength) do
    Group
    |> Ash.Query.for_read(:read_with_archived, %{}, authorize?: false)
    |> Ash.Query.filter(id == ^group_id)
    |> Ash.Query.lock(strength)
    |> Ash.read_one!()
  end
end
