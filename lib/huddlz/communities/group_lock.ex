defmodule Huddlz.Communities.GroupLock do
  @moduledoc """
  The group's row lock, for a change that has to be settled against the
  others in its group and is not asking whether the group is active:
  leaving, and closing the groups of a deleted account.

  It is the row `RequireActiveGroup` locks for RSVPs, removal, role changes
  and huddl edits, and it is taken at the same place: before any membership
  or huddl row of the group. Two changes in one group therefore run one
  after the other, the later one reads what the earlier one committed, and
  neither can hold a row the other is waiting for.
  """

  alias Huddlz.Communities.Group

  require Ash.Query

  @doc """
  Locks the group's row until the transaction ends and returns it as it now
  stands, archived or not; `nil` when the group is gone.
  """
  @spec take(Ecto.UUID.t()) :: Group.t() | nil
  def take(group_id) do
    Group
    |> Ash.Query.for_read(:read_with_archived, %{}, authorize?: false)
    |> Ash.Query.filter(id == ^group_id)
    # Shuts out every other taker of this lock, and no more: a row that only
    # points at the group (a reminder, a notification) is not held up.
    |> Ash.Query.lock("FOR NO KEY UPDATE")
    |> Ash.read_one!()
  end
end
