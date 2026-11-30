defmodule Huddlz.Communities.GroupMember.Changes.HoldGroup do
  @moduledoc """
  Takes the group's row lock before a membership is touched, at the strength
  the write would take later anyway.

  Leaving deletes the membership and then closes the person's reminder for
  the group, whose foreign key locks the group's row. A removal or role
  change locks the group first and the membership second. Taken in opposite
  orders the two can wait on each other, so leaving asks for the group first
  too. A key-share lock is enough to keep the order and lets several people
  leave at once; it does not ask whether the group is active, because a
  person can always leave.
  """
  use Ash.Resource.Change

  alias Huddlz.Communities.Group

  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(
      changeset,
      fn changeset ->
        Group
        |> Ash.Query.for_read(:read_with_archived, %{}, authorize?: false)
        |> Ash.Query.filter(id == ^changeset.data.group_id)
        |> Ash.Query.select([:id])
        |> Ash.Query.lock("FOR KEY SHARE")
        |> Ash.read_one!()

        changeset
      end,
      prepend?: true
    )
  end
end
