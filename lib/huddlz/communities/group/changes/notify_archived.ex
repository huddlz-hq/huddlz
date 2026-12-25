defmodule Huddlz.Communities.Group.Changes.NotifyArchived do
  @moduledoc """
  Enqueues B6 (group_archived) notifications when a group is archived or permanently deleted.

  Captures member user_ids in `before_action` because the GroupMember
  rows cascade-delete with the group. The actor (the user destroying
  the group, typically the owner) is excluded from the recipients.
  Queues delivery inside the action transaction.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Huddlz.Accounts.User
  alias Huddlz.Communities.GroupLock
  alias Huddlz.Communities.GroupMember
  alias Huddlz.Communities.Huddl.Changes.RecipientHelpers
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Payload

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.before_action(&capture_members/1)
    |> Ash.Changeset.after_action(&notify/2)
  end

  defp capture_members(cs) do
    # Joining and adding a member take this lock first, so a membership that
    # commits while the group is closing is either already counted here or
    # refused. The delete that follows takes the same row anyway.
    group = GroupLock.take(cs.data.id)

    member_ids =
      GroupMember
      |> Ash.Query.filter(group_id == ^cs.data.id)
      |> Ash.Query.select([:user_id])
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.user_id)

    # The owner is named by the group itself and counts whether or not their
    # membership row is there.
    user_ids = Enum.uniq([group && group.owner_id | member_ids]) -- [nil]
    Ash.Changeset.put_context(cs, :group_member_ids, user_ids)
  end

  defp notify(cs, group) do
    payload = payload(cs.action.name, group)

    # One at a time: the group closes even if somebody's notice cannot be
    # queued, and that must not cost everyone after them theirs.
    for user_id <- cs.context.group_member_ids -- [RecipientHelpers.actor_id(cs)],
        {:ok, user} <- [Ash.get(User, user_id, authorize?: false)] do
      Notifications.deliver(user, :group_archived, payload)
    end

    {:ok, group}
  end

  defp payload(:archive, group) do
    archived_at = DateTime.to_iso8601(group.archived_at)
    Map.put(Payload.group(group), "archived_at", archived_at)
  end

  # Once the group is deleted there is no page left to name.
  defp payload(_destroy, group), do: Map.delete(Payload.group(group), "group_slug")
end
