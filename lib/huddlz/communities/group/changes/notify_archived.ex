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
  alias Huddlz.Communities.Group
  alias Huddlz.Communities.GroupMember
  alias Huddlz.Notifications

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
    group = lock_group(cs.data.id)

    member_ids =
      GroupMember
      |> Ash.Query.filter(group_id == ^cs.data.id)
      |> Ash.Query.select([:user_id])
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.user_id)

    # The owner is named by the group itself and counts whether or not their
    # membership row is there.
    user_ids = Enum.uniq([group && group.owner_id | member_ids]) -- [nil]

    actor_id =
      case cs.context[:private][:actor] do
        %{id: id} -> id
        _ -> nil
      end

    recipients = Enum.reject(user_ids, &(&1 == actor_id))

    cs
    |> Ash.Changeset.put_context(:group_archived_recipients, recipients)
    |> Ash.Changeset.put_context(:group_member_ids, user_ids)
  end

  defp lock_group(group_id) do
    Group
    |> Ash.Query.for_read(:read_with_archived, %{}, authorize?: false)
    |> Ash.Query.filter(id == ^group_id)
    |> Ash.Query.select([:id, :owner_id])
    |> Ash.Query.lock("FOR UPDATE")
    |> Ash.read_one!()
  end

  defp notify(cs, group) do
    recipients = cs.context[:group_archived_recipients] || []

    payload = %{
      "group_id" => group.id,
      "group_name" => to_string(group.name)
    }

    payload =
      if cs.action.name == :archive do
        Map.merge(payload, %{
          "group_slug" => group.slug,
          "archived_at" => DateTime.to_iso8601(group.archived_at)
        })
      else
        payload
      end

    for user_id <- recipients do
      case Ash.get(User, user_id, authorize?: false) do
        {:ok, user} -> Notifications.deliver(user, :group_archived, payload)
        _ -> :noop
      end
    end

    {:ok, group}
  end
end
