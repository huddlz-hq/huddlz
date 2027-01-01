defmodule HuddlzWeb.OrganizeLive.Workspace do
  @moduledoc "Group access and archival status shared by organizer pages."
  use HuddlzWeb, :html

  import Phoenix.LiveView, only: [connected?: 1, put_flash: 3, push_navigate: 2]

  alias Huddlz.Communities
  alias Huddlz.Communities.MembershipEvents
  alias HuddlzWeb.Live.ErrorHelpers

  def open(socket, slug) do
    case Communities.get_group_for_organize(slug, read_options(socket)) do
      {:ok, group} ->
        assign_group(socket, group)

      {:error, _error} ->
        unavailable(socket, "That group doesn't exist, or you don't organize it.")
    end
  end

  def refresh(socket) do
    group = socket.assigns.group

    case Communities.get_group_for_organize_by_id(group.id, read_options(socket)) do
      {:error, error} ->
        if ErrorHelpers.unavailable?(error) do
          unavailable(socket, "Your organizer access to #{group.name} has changed.")
        else
          {:error, socket}
        end

      {:ok, group} ->
        assign_group(socket, group)
    end
  end

  defp read_options(socket) do
    [actor: socket.assigns.current_user, load: [:current_image_url, :member_count]]
  end

  defp assign_group(socket, group) do
    if connected?(socket) && socket.assigns[:subscribed_group_id] != group.id do
      :ok = MembershipEvents.subscribe(group.id)
    end

    {:ok,
     assign(socket,
       group: group,
       subscribed_group_id: group.id,
       page_title: "#{group.name} · Organizer"
     )}
  end

  defp unavailable(socket, error_message) do
    {:error, socket |> put_flash(:error, error_message) |> push_navigate(to: ~p"/organize")}
  end

  @doc "What a group's membership (with its user loaded) is called."
  def member_name(%{user: %{display_name: name}}) when is_binary(name) and name != "", do: name
  def member_name(%{user: %{email: email}}) when is_binary(email), do: email
  def member_name(_), do: "Unknown member"

  attr :group, :map, required: true
  attr :current_user, :map, required: true

  def archived_banner(assigns) do
    ~H"""
    <section
      :if={@group && @group.archived_at}
      id="organizer-archived-banner"
      class="panel mb-6"
      role="status"
    >
      <h2>This group is archived</h2>
      <p>History is read-only. Ownership can transfer without reopening the group.</p>
      <.link
        :if={@group.owner_id == @current_user.id}
        navigate={~p"/organize/#{@group.slug}/settings"}
        class="btn-secondary"
      >Group settings</.link>
    </section>
    """
  end
end
