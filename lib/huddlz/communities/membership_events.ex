defmodule Huddlz.Communities.MembershipEvents do
  @moduledoc """
  Publishes group membership changes to mounted LiveViews.

  Domain actions remain the source of truth. The messages only prompt
  connected views to re-read through those authorized actions.

  A notifier, so a message goes out only once the change has committed: a
  change rolled back by a surrounding transaction says nothing. The
  surrounding transaction has to be Ash's (`Ash.transact/2`): Ash cannot see
  a bare repo transaction commit, and a change made inside one is never
  announced.
  """

  alias Huddlz.Accounts.AccessEvents

  @pubsub Huddlz.PubSub

  @behaviour Ash.Notifier

  @impl true
  def requires_original_data?(_resource, _action), do: false

  @impl true
  def notify(%Ash.Notifier.Notification{action: %{name: name}, data: member})
      when name in [:join_group, :add_member, :add_owner, :accept_invitation] do
    broadcast(member.group_id, member.user_id)
  end

  def notify(%Ash.Notifier.Notification{action: %{name: name}, data: member})
      when name in [:leave_group, :set_role, :remove_member] do
    broadcast_access_change(member.group_id, member.user_id)
  end

  def notify(%Ash.Notifier.Notification{
        action: %{name: :change_role},
        changeset: %Ash.Changeset{data: %{role: previous_role}},
        data: %{role: role} = member
      })
      when previous_role != role do
    broadcast_access_change(member.group_id, member.user_id)
  end

  # A handover is announced by its two role changes (`:set_role` above). An
  # owner whose membership row is missing has no role change to announce it,
  # so `TransferOwnership` names them and they are told from here.
  def notify(%Ash.Notifier.Notification{
        resource: Huddlz.Communities.Group,
        action: %{name: :transfer_ownership},
        metadata: %{owner_without_membership: user_id},
        data: %{id: group_id}
      })
      when is_binary(user_id) do
    broadcast_access_change(group_id, user_id)
  end

  # A group that is permanently deleted takes its memberships with it.
  # `NotifyArchived` reads who the members were before the rows go. Only
  # their own pages are told: there is no roster left for anyone to re-read.
  # An archived group keeps its memberships, and open pages already follow
  # the archive itself.
  def notify(%Ash.Notifier.Notification{
        resource: Huddlz.Communities.Group,
        action: %{name: :destroy},
        changeset: %Ash.Changeset{context: %{group_member_ids: user_ids}},
        data: %{id: group_id}
      }) do
    Enum.each(user_ids, &AccessEvents.changed(&1, group_id))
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
  A role changed or a membership ended. Besides the usual refresh, the pages
  the affected people have open that show the group decide again whether they
  may see it.
  """
  def broadcast_access_change(group_id, affected_user_ids) when is_binary(group_id) do
    # The affected people hear this first: their pages visit themselves again
    # at the address they are on, before any in-place refresh can move them.
    affected_user_ids
    |> List.wrap()
    |> Enum.uniq()
    |> Enum.each(&AccessEvents.changed(&1, group_id))

    broadcast(group_id, affected_user_ids)
  end

  defp topic(group_id), do: "group-membership:#{group_id}"
  defp user_topic(user_id), do: "user-membership:#{user_id}"
end
