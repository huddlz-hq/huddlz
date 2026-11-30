defmodule Huddlz.Communities.GroupMember.Changes.NotifyRoleChanged do
  @moduledoc """
  Enqueues B4 (group_role_changed) when a member's role changes via
  :change_role. The recipient is the affected member. No email is sent
  if the role didn't actually change.
  """

  use Ash.Resource.Change

  alias Huddlz.Accounts.User
  alias Huddlz.Communities.Group
  alias Huddlz.Communities.MembershipEvents
  alias Huddlz.Notifications

  @impl true
  # The role before is read from the changeset as it was written, not as it
  # was built: the membership may have been read again under the group's lock.
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.after_action(fn %{data: %{role: previous_role}}, member ->
      if previous_role != member.role do
        deliver(member, previous_role)
      end

      {:ok, member}
    end)
    |> Ash.Changeset.after_transaction(fn
      %{data: %{role: previous_role}}, {:ok, member} = result
      when previous_role != member.role ->
        MembershipEvents.broadcast(member.group_id, member.user_id)
        result

      _changeset, result ->
        result
    end)
  end

  defp deliver(member, previous_role) do
    with {:ok, user} <- Ash.get(User, member.user_id, authorize?: false),
         {:ok, group} <- Ash.get(Group, member.group_id, authorize?: false) do
      Notifications.deliver(user, :group_role_changed, %{
        "group_id" => group.id,
        "group_name" => to_string(group.name),
        "group_slug" => group.slug,
        "previous_role" => to_string(previous_role),
        "new_role" => to_string(member.role)
      })
    end
  end
end
