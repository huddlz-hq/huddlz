defmodule Huddlz.Communities.Group.Changes.LockLifecycle do
  @moduledoc "Serializes group lifecycle transitions against the current persisted state."
  use Ash.Resource.Change

  alias Huddlz.Communities.GroupLock

  @impl true
  def change(changeset, _, context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      group = GroupLock.take(changeset.data.id)

      cond do
        is_nil(group) ->
          Ash.Changeset.add_error(changeset, "This group is no longer available.")

        context.actor && context.actor.id != group.owner_id ->
          Ash.Changeset.add_error(changeset, "Only the current owner can manage this group.")

        changeset.action.name == :archive && not is_nil(group.archived_at) ->
          Ash.Changeset.add_error(changeset, "This group is already archived.")

        true ->
          %{changeset | data: group}
      end
    end)
  end
end
