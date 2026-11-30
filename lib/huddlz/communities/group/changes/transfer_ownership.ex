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

  require Ash.Query

  alias Ash.Notifier.Notification
  alias Huddlz.Accounts.User
  alias Huddlz.Communities.Group
  alias Huddlz.Communities.GroupMember
  alias Huddlz.Communities.MembershipEvents
  alias Huddlz.Notifications

  @impl true
  def change(changeset, _opts, _context) do
    new_owner_id = Ash.Changeset.get_argument(changeset, :new_owner_id)
    previous_owner_id = changeset.data.owner_id

    changeset
    |> Ash.Changeset.force_change_attribute(:owner_id, new_owner_id)
    |> Ash.Changeset.after_action(fn cs, group ->
      with {:ok, demoted?} <- demote(group.id, previous_owner_id, cs),
           :ok <- promote(group.id, new_owner_id, cs) do
        notify(group, previous_owner_id, new_owner_id)
        {:ok, group, unannounced(demoted?, previous_owner_id, group, cs)}
      end
    end)
  end

  defp notify(group, previous_owner_id, new_owner_id) do
    previous_owner =
      case Ash.get(User, previous_owner_id, authorize?: false) do
        {:ok, %User{} = u} -> u
        _ -> nil
      end

    new_owner =
      case Ash.get(User, new_owner_id, authorize?: false) do
        {:ok, %User{} = u} -> u
        _ -> nil
      end

    base = %{
      "group_id" => group.id,
      "group_name" => to_string(group.name),
      "group_slug" => group.slug,
      "previous_owner_id" => previous_owner_id,
      "new_owner_id" => new_owner_id,
      "previous_owner_display_name" => previous_owner && previous_owner.display_name,
      "new_owner_display_name" => new_owner && new_owner.display_name
    }

    if previous_owner do
      Notifications.deliver(
        previous_owner,
        :group_ownership_transferred,
        Map.put(base, "role", "previous_owner")
      )
    end

    if new_owner do
      Notifications.deliver(
        new_owner,
        :group_ownership_transferred,
        Map.put(base, "role", "new_owner")
      )
    end
  end

  # Whether a membership was there to demote.
  defp demote(_group_id, nil, _cs), do: {:ok, false}

  defp demote(group_id, user_id, cs) do
    case fetch_membership(group_id, user_id) do
      nil ->
        {:ok, false}

      membership ->
        membership
        |> Ash.Changeset.for_update(:set_role, %{role: :organizer}, Huddlz.Audit.nested_opts(cs))
        |> Ash.update(authorize?: false)
        |> ok_or_error()
        |> with_ok(true)
    end
  end

  defp with_ok(:ok, value), do: {:ok, value}
  defp with_ok(error, _value), do: error

  # The outgoing owner's demotion announces the handover to them. With no
  # membership to demote there is no such announcement, so one is added for
  # the same notifier, which sends it once the outermost transaction commits.
  defp unannounced(false, previous_owner_id, group, cs) when is_binary(previous_owner_id) do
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

  defp unannounced(_demoted?, _previous_owner_id, _group, _cs), do: []

  defp promote(group_id, user_id, cs) do
    case fetch_membership(group_id, user_id) do
      nil ->
        {:error, "new owner must already be a group member"}

      membership ->
        membership
        |> Ash.Changeset.for_update(:set_role, %{role: :owner}, Huddlz.Audit.nested_opts(cs))
        |> Ash.update(authorize?: false)
        |> ok_or_error()
    end
  end

  defp ok_or_error({:ok, _}), do: :ok
  defp ok_or_error({:error, reason}), do: {:error, reason}

  defp fetch_membership(group_id, user_id) do
    GroupMember
    |> Ash.Query.filter(group_id == ^group_id and user_id == ^user_id)
    |> Ash.read_one!(authorize?: false)
  end
end
