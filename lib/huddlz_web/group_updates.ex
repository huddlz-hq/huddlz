defmodule HuddlzWeb.GroupUpdates do
  @moduledoc """
  What an open page about one or more groups hears while it stays open.

    * `{:group_changed, group_id}` - a group's details, archival or deletion
    * `{:group_membership_changed, group_id}` - who belongs to it, and as what
    * `{:huddl_changed, huddl_id}` - one of its huddlz, or an RSVP to it
    * `{:invitation_changed, invitation_id}` - an invitation sent or settled
    * `{:locations_changed, group_id}` - a saved location added, renamed or deleted

  The messages carry no details. A page reads again as its own viewer, so it
  never shows more than a fresh visit would.
  """

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [connected?: 1]

  alias Huddlz.Communities
  alias Huddlz.Communities.MembershipEvents

  @doc "Hears about the group and its members."
  def follow_group(socket, %{id: id}), do: follow(socket, details: id, members: id)

  @doc "Hears about the group, its members and its huddlz."
  def follow_group_and_huddlz(socket, %{id: id}),
    do: follow(socket, details: id, members: id, huddlz: id)

  @doc "Hears the same news about every group the person is in, on the page or not."
  def follow_own_groups(socket, news) do
    user = socket.assigns.current_user
    groups = Communities.groups_for_actor!(:all, actor: user, query: [select: [:id]])
    follow_groups(socket, Enum.map(groups, & &1.id), news)
  end

  @doc "Hears the same news about each group."
  def follow_groups(socket, group_ids, news),
    do: follow(socket, for(id <- group_ids, topic <- news, do: {topic, id}))

  @doc """
  Hears about a group's `:details`, `:members`, `:huddlz`, `:invitations` or
  `:locations`, each with the group's id, about the `:rsvps` or `:invites` of a person, with
  theirs, about one `:huddl`, with its own, or about `:published`, every huddl
  as it is published. A page comes through here again whenever it reads its
  groups, and hears each only once.
  """
  def follow(socket, sources) do
    followed = Map.get(socket.assigns, :followed, MapSet.new())
    new = MapSet.difference(MapSet.new(sources), followed)
    if connected?(socket), do: Enum.each(new, &subscribe/1)
    assign(socket, :followed, MapSet.union(followed, new))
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

  defp subscribe({:members, id}), do: :ok = MembershipEvents.subscribe(id)
  defp subscribe(:published), do: subscribe("huddl:published")
  defp subscribe({:huddl, id}), do: subscribe("huddl:#{id}")
  defp subscribe({:details, id}), do: subscribe("group:#{id}")
  defp subscribe({:huddlz, id}), do: subscribe("huddl:group:#{id}")
  defp subscribe({:invitations, id}), do: subscribe("group_invitation:group:#{id}")
  defp subscribe({:locations, id}), do: subscribe("group_location:group:#{id}")
  defp subscribe({:rsvps, user_id}), do: subscribe("huddl:attendee:#{user_id}")
  defp subscribe({:invites, user_id}), do: subscribe("group_invitation:invitee:#{user_id}")
  defp subscribe(topic), do: :ok = Phoenix.PubSub.subscribe(Huddlz.PubSub, topic)
end
