defmodule Huddlz.Communities.Group.Changes.TransferOwnership do
  @moduledoc """
  Implements the side-effects of `Group.:transfer_ownership`:

    * Sets `owner_id` to the new owner.
    * Demotes the previous owner's GroupMember row to `:organizer`.
    * Promotes the new owner's existing GroupMember row to `:owner`.
    * Enqueues B7 notifications to both the previous and new owners.

  Runs as a single `after_action` hook so it lands inside the same Ash
  transaction as the owner_id update.

  The two role changes announce themselves: each goes through
  `GroupMember.:set_role`, whose notifier tells that person's open pages and
  refreshes the roster once the outermost transaction has committed. An
  outgoing owner with no membership row has no role change, so the action
  adds one notification of its own for the same notifier to send.
  """

  use Ash.Resource.Change

  alias Ash.Notifier.Notification
  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.Group
  alias Huddlz.Communities.GroupMember
  alias Huddlz.Communities.MembershipEvents
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Payload

  @impl true
  def change(changeset, _opts, _context) do
    new_owner_id = Ash.Changeset.get_argument(changeset, :new_owner_id)
    previous_owner_id = changeset.data.owner_id

    changeset
    |> Ash.Changeset.force_change_attribute(:owner_id, new_owner_id)
    |> Ash.Changeset.after_action(fn cs, group ->
      with {:ok, demoted} <- set_role(group, previous_owner_id, :organizer, cs),
           {:ok, %GroupMember{}} <- set_role(group, new_owner_id, :owner, cs) do
        notify(group, previous_owner_id, new_owner_id)
        {:ok, group, unannounced(demoted, previous_owner_id, group, cs)}
      else
        {:ok, nil} -> {:error, "new owner must already be a group member"}
        {:error, error} -> {:error, error}
      end
    end)
  end

  # The membership with its new role, or nil when there is none to change.
  defp set_role(group, user_id, role, cs) do
    opts = [authorize?: false, not_found_error?: false]

    with {:ok, %GroupMember{} = member} <- Communities.get_group_member(group.id, user_id, opts),
         do: Communities.set_member_role(member, role, Huddlz.Audit.nested_opts(cs))
  end

  defp notify(group, previous_owner_id, new_owner_id) do
    previous_owner = user(previous_owner_id)
    new_owner = user(new_owner_id)

    payload =
      Map.merge(Payload.group(group), %{
        "previous_owner_id" => previous_owner_id,
        "new_owner_id" => new_owner_id,
        "previous_owner_display_name" => previous_owner && previous_owner.display_name,
        "new_owner_display_name" => new_owner && new_owner.display_name
      })

    for {%User{} = user, role} <- [{previous_owner, "previous_owner"}, {new_owner, "new_owner"}] do
      Notifications.deliver(user, :group_ownership_transferred, Map.put(payload, "role", role))
    end
  end

  defp user(id) do
    case Ash.get(User, id, authorize?: false) do
      {:ok, user} -> user
      _ -> nil
    end
  end

  # The outgoing owner's demotion announces the handover to them. With no
  # membership to demote there is no such announcement, so one is added for
  # the same notifier, which sends it once the outermost transaction commits.
  defp unannounced(nil, previous_owner_id, group, cs) do
    [
      Notification.new(Group,
        data: group,
        action: cs.action,
        changeset: cs,
        for: [MembershipEvents],
        metadata: %{owner_without_membership: previous_owner_id}
      )
    ]
  end

  defp unannounced(_demoted, _previous_owner_id, _group, _cs), do: []
end
