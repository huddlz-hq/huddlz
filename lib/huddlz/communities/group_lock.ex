defmodule Huddlz.Communities.GroupLock do
  @moduledoc """
  The group's row lock for closing a group for good: the groups a deleted
  account owns, and a group being permanently deleted. Nothing else uses it.
  A leave in particular takes no lock on its group.

  Both go on to take many of the group's rows, so they start here, with the
  lock everything else in the group asks for first (`RequireActiveGroup`).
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
    # The strength archiving and deleting ask for in the end. Closing a group
    # cancels its huddlz first; asked for only then, this lock would wait on
    # rows that point at the group while their writers wait on a huddl
    # already held here.
    |> Ash.Query.lock("FOR UPDATE")
    |> Ash.read_one!()
  end
end
