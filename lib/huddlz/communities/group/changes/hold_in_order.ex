defmodule Huddlz.Communities.Group.Changes.HoldInOrder do
  @moduledoc """
  Deleting a group for good deletes its memberships and its huddlz with it,
  in whatever order the database reaches them. Their rows are locked here
  first, in the order every other change takes them: the group, then its
  memberships, then its huddlz by id. A leave, a removal or an account
  release working through the same rows cannot then cross the deletion.
  """

  use Ash.Resource.Change

  alias Huddlz.Communities.{GroupLock, GroupMember, Huddl}
  alias Huddlz.Communities.Huddl.Changes.LockedHuddl

  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, &hold/1, prepend?: true)
  end

  defp hold(%{data: %{id: group_id}} = changeset) do
    GroupLock.take(group_id)

    GroupMember
    |> Ash.Query.filter(group_id == ^group_id)
    |> Ash.Query.select(:id)
    |> Ash.Query.sort(id: :asc)
    |> Ash.Query.lock("FOR UPDATE")
    |> Ash.read!(authorize?: false)

    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(group_id == ^group_id)
    |> LockedHuddl.hold_in_order()

    changeset
  end
end
