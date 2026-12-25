defmodule Huddlz.Communities.GroupMember.Changes.Notify do
  @moduledoc """
  Raises the notification a changed membership calls for, named by `:trigger`:

    * `:group_member_joined` (B1) tells the group's owner and organizers that
      someone joined, except the person who did.
    * `:group_member_added` (B2) tells someone they were added to a *private*
      group. Joining a public group is their own doing and needs no email.
    * `:group_member_removed` (B3) tells someone they were removed. Leaving is
      B5 and gets no email.
    * `:group_role_changed` (B4) tells someone their role is a different one now.

  Nobody is told that they added or removed themselves.
  """

  use Ash.Resource.Change

  alias Huddlz.Accounts.User
  alias Huddlz.Communities.Group
  alias Huddlz.Communities.Huddl.Changes.RecipientHelpers
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Payload

  @impl true
  def change(changeset, [trigger: trigger], _context) do
    Ash.Changeset.after_action(changeset, fn cs, member ->
      if due?(trigger, cs, member), do: notify(trigger, cs, member)
      {:ok, member}
    end)
  end

  defp due?(:group_member_joined, _cs, _member), do: true

  # The role before is read from the changeset as it was written, not as it
  # was built: the membership may have been read again under the group's lock.
  defp due?(:group_role_changed, cs, member), do: cs.data.role != member.role
  defp due?(_trigger, cs, member), do: member.user_id != RecipientHelpers.actor_id(cs)

  defp notify(trigger, cs, member) do
    with {:ok, group} <- Ash.get(Group, member.group_id, authorize?: false),
         false <- trigger == :group_member_added and group.is_public,
         {:ok, user} <- Ash.get(User, member.user_id, authorize?: false),
         do: notify(trigger, cs, member, group, user)
  end

  defp notify(:group_member_joined, _cs, member, group, joiner) do
    details = %{"joiner_id" => joiner.id, "joiner_display_name" => joiner.display_name}

    member.group_id
    |> RecipientHelpers.group_organizer_user_ids(exclude: joiner.id)
    |> Notifications.deliver_many(:group_member_joined, Map.merge(Payload.group(group), details))
  end

  defp notify(:group_member_added, _cs, _member, group, user),
    do: Notifications.deliver(user, :group_member_added, Payload.group(group))

  defp notify(:group_member_removed, _cs, _member, group, user) do
    payload = Map.delete(Payload.group(group), "group_slug")
    Notifications.deliver(user, :group_member_removed, payload)
  end

  defp notify(:group_role_changed, cs, member, group, user) do
    roles = %{
      "previous_role" => to_string(cs.data.role),
      "new_role" => to_string(member.role)
    }

    Notifications.deliver(user, :group_role_changed, Map.merge(Payload.group(group), roles))
  end
end
