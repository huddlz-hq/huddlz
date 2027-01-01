defmodule HuddlzWeb.GroupUpdates do
  @moduledoc """
  What an open page about a group hears while it stays open.

    * `{:group_changed, group_id}` - its details, archival or deletion
    * `{:group_membership_changed, group_id}` - who belongs to it, and as what
    * `{:huddl_changed, huddl_id}` - one of its huddlz, if the page follows those

  The messages carry no details. A page reads again as its own viewer, so it
  never shows more than a fresh visit would.
  """

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [connected?: 1]

  alias Huddlz.Communities.MembershipEvents

  @doc "Hears about the group and its members."
  def follow_group(socket, group), do: follow(socket, group, &subscribe_to_group/1)

  @doc "Hears about the group, its members and its huddlz."
  def follow_group_and_huddlz(socket, group) do
    follow(socket, group, fn id ->
      subscribe_to_group(id)
      Phoenix.PubSub.subscribe(Huddlz.PubSub, "huddl:group:#{id}")
    end)
  end

  @doc """
  Forgets the huddl changes still waiting to be heard. A series changes all
  its dates at once, and one reading answers for every one of them.
  """
  def skip_waiting_huddl_changes do
    receive do
      {:huddl_changed, _huddl_id} -> skip_waiting_huddl_changes()
    after
      0 -> :ok
    end
  end

  # A page comes through here again whenever its address changes.
  defp follow(%{assigns: %{followed_group_id: id}} = socket, %{id: id}, _subscribe), do: socket

  defp follow(socket, group, subscribe) do
    if connected?(socket), do: subscribe.(group.id)
    assign(socket, :followed_group_id, group.id)
  end

  defp subscribe_to_group(id) do
    :ok = MembershipEvents.subscribe(id)
    Phoenix.PubSub.subscribe(Huddlz.PubSub, "group:#{id}")
  end
end
