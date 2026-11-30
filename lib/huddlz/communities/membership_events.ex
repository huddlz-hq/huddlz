defmodule Huddlz.Communities.MembershipEvents do
  @moduledoc """
  Publishes group membership changes to mounted LiveViews.

  Domain actions remain the source of truth. The messages only prompt
  connected views to re-read through those authorized actions.
  """

  alias Huddlz.Accounts.AccessEvents

  @pubsub Huddlz.PubSub

  @behaviour Ash.Notifier

  @impl true
  def requires_original_data?(_resource, _action), do: false

  @impl true
  def notify(%Ash.Notifier.Notification{action: %{name: name}, data: member})
      when name in [:join_group, :add_member, :accept_invitation] do
    broadcast(member.group_id, member.user_id)
  end

  def notify(%Ash.Notifier.Notification{action: %{name: name}, data: member})
      when name in [:leave_group, :set_role] do
    broadcast_access_change(member.group_id, member.user_id)
  end

  def notify(_notification), do: :ok

  def subscribe(group_id) when is_binary(group_id) do
    Phoenix.PubSub.subscribe(@pubsub, topic(group_id))
  end

  def subscribe_to_user(user_id) when is_binary(user_id) do
    Phoenix.PubSub.subscribe(@pubsub, user_topic(user_id))
  end

  def broadcast(group_id, affected_user_ids \\ []) when is_binary(group_id) do
    Phoenix.PubSub.broadcast(@pubsub, topic(group_id), {:group_membership_changed, group_id})

    affected_user_ids
    |> List.wrap()
    |> Enum.uniq()
    |> Enum.each(fn user_id ->
      Phoenix.PubSub.broadcast(
        @pubsub,
        user_topic(user_id),
        {:organizer_access_changed, user_id}
      )
    end)
  end

  @doc """
  A role changed or a membership ended. Besides the usual refresh, every page
  the affected people have open decides again whether they may see it.
  """
  def broadcast_access_change(group_id, affected_user_ids) when is_binary(group_id) do
    broadcast(group_id, affected_user_ids)

    affected_user_ids
    |> List.wrap()
    |> Enum.uniq()
    |> Enum.each(&AccessEvents.changed/1)
  end

  defp topic(group_id), do: "group-membership:#{group_id}"
  defp user_topic(user_id), do: "user-membership:#{user_id}"
end
