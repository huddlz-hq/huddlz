defmodule HuddlzWeb.NotificationsLive do
  @moduledoc """
  LiveView at `/notifications`. Notification inbox for the signed-in user.
  Two filter chips driven by `?filter=`: default `inbox` is no param;
  `invites` shows pending group invitations (a live view of
  `Huddlz.Communities.GroupInvitation`, not a notification log). Both follow
  what arrives or is settled while the page is open. `?page=N` paginates the
  active filter.

  Replaces the `/me?tab=updates` and `/me?tab=invites` tabs from the legacy
  member dashboard. Redirects from those legacy paths land users on the
  matching filter.
  """
  use HuddlzWeb, :live_view

  import HuddlzWeb.GroupUpdates, only: [follow: 2]
  import HuddlzWeb.Live.Helpers.ParamHelpers
  import HuddlzWeb.Moments, only: [wake_at: 2]

  alias Huddlz.Communities
  alias Huddlz.Communities.JoinSource
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Notification
  alias Huddlz.Notifications.Target
  alias HuddlzWeb.Layouts
  require Logger

  @page_size 20
  @valid_filters ~w(inbox invites)

  # Names, not atoms: a stored notification can name a trigger that is gone.
  @transactional_triggers for {trigger, %{category: :transactional}} <-
                                Notifications.Triggers.all(),
                              do: Atom.to_string(trigger)

  on_mount {HuddlzWeb.LiveUserAuth, :live_user_required}
  on_mount {HuddlzWeb.LiveUserAuth, :app}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Notifications")
     |> assign(:filter, :inbox)
     |> assign(:items_empty?, true)
     |> assign(:notification_targets, %{})
     |> assign(:counts, %{inbox: 0, invites: 0})
     |> assign(:page_info, page_info(0, 1, @page_size))
     |> stream_configure(:notifications, dom_id: &"notification-#{&1.id}")
     |> stream_configure(:invitations, dom_id: &"invitation-#{&1.id}")
     |> stream(:notifications, [])
     |> stream(:invitations, [])
     |> follow(invites: socket.assigns.current_user.id)}
  end

  @impl true
  def handle_params(%{"id" => id}, _uri, socket) do
    user = socket.assigns.current_user

    with {:ok, notification} <- Notifications.get_notification(id, actor: user),
         {:available, destination} <- Target.resolve(notification, user) do
      _ = Notifications.mark_read(notification, actor: user)
      {:noreply, go_to(socket, destination)}
    else
      _ ->
        {:noreply,
         socket
         |> put_flash(:info, resolved_target_message())
         |> push_navigate(to: ~p"/notifications")}
    end
  end

  def handle_params(params, _uri, socket),
    do: {:noreply, load(socket, parse_filter(params["filter"]), parse_page(params["page"]))}

  @impl true
  def handle_info({news, _id}, socket)
      when news in [:notification_unread_count_changed, :invitation_changed],
      do: {:noreply, refresh(socket)}

  def handle_info(:moment_passed, socket), do: {:noreply, refresh(socket)}

  @impl true
  def handle_event("change_page", %{"page" => page_str}, socket) do
    page = parse_page(page_str)
    {:noreply, push_patch(socket, to: filter_path(socket.assigns.filter, page))}
  end

  def handle_event("mark_read", %{"id" => id}, socket) do
    user = socket.assigns.current_user

    with {:ok, notification} <- Ash.get(Notification, id, actor: user),
         {:ok, _} <- Notifications.mark_read(notification, actor: user) do
      {:noreply, refresh(socket)}
    else
      {:error, reason} ->
        Logger.warning("NotificationsLive mark_read failed: #{inspect(reason)}")
        {:noreply, socket}
    end
  end

  def handle_event("mark_all_read", _params, socket) do
    user = socket.assigns.current_user

    case Notifications.mark_all_read(user) do
      :ok ->
        {:noreply, refresh(socket)}

      {:error, reason} ->
        Logger.warning("NotificationsLive mark_all_read failed: #{inspect(reason)}")
        {:noreply, socket}
    end
  end

  defp refresh(socket),
    do: load(socket, socket.assigns.filter, socket.assigns.page_info.current_page)

  defp load(socket, filter, page) do
    user = socket.assigns.current_user

    socket =
      socket
      |> assign(:filter, filter)
      |> assign(:counts, load_counts(user))
      |> load_results(filter, page, user)

    total_pages = socket.assigns.page_info.total_pages

    if page > total_pages,
      do: push_patch(socket, to: filter_path(filter, total_pages)),
      else: socket
  end

  # A destination that names where it came from is loaded as a page, so that
  # JoinSourceTag sees the request and takes the tag off the address.
  defp go_to(socket, destination) do
    if JoinSource.tagged?(destination),
      do: redirect(socket, to: destination),
      else: push_navigate(socket, to: destination)
  end

  defp parse_filter(value) when value in @valid_filters, do: String.to_existing_atom(value)
  defp parse_filter(_), do: :inbox

  defp load_counts(user) do
    %{
      inbox: count_or_zero(Notifications.unread_count(user)),
      invites: count_or_zero(Communities.count_pending_group_invitations_for_user(actor: user))
    }
  end

  defp count_or_zero({:ok, count}), do: count
  defp count_or_zero(_error), do: 0

  defp load_results(socket, filter, page, user) do
    opts = [
      actor: user,
      page: [limit: @page_size, offset: (page - 1) * @page_size, count: true]
    ]

    {results, page_info} =
      case fetch_page(filter, opts) do
        {:ok, %Ash.Page.Offset{results: results, count: count}} ->
          {results, page_info(count, page, @page_size)}

        {:error, reason} ->
          Logger.warning("NotificationsLive load failed: #{inspect(reason)}")
          {[], page_info(0, 1, @page_size)}
      end

    socket
    |> assign(:items_empty?, results == [])
    |> assign(:notification_targets, resolve_targets(filter, results, user))
    |> assign(:page_info, page_info)
    |> stream(stream_name(filter), results, reset: true)
    |> wake_at(for %{expires_at: expires_at} <- results, do: expires_at)
  end

  defp stream_name(:inbox), do: :notifications
  defp stream_name(:invites), do: :invitations

  defp fetch_page(:inbox, opts), do: Notifications.list_for_user(opts)

  defp fetch_page(:invites, opts),
    do: Communities.list_pending_group_invitations_for_user(opts)

  defp filter_path(filter, page) do
    filter = if filter == :inbox, do: [], else: [filter: filter]
    page = if page > 1, do: [page: page], else: []
    ~p"/notifications?#{filter ++ page}"
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      unread_notification_count={@unread_notification_count}
      sidebar_owned_groups={@sidebar_owned_groups}
      active="notifications"
    >
      <.page_head title="Notifications">
        {filter_blurb(@filter)}
        <:actions :if={@filter == :inbox and @counts.inbox > 0}>
          <button type="button" class="btn-secondary" phx-click="mark_all_read">
            Mark all as read
          </button>
        </:actions>
      </.page_head>

      <nav class="filters" aria-label="Notification filters">
        <.chip
          patch={filter_path(:inbox, 1)}
          active={@filter == :inbox}
          count={"#{@counts.inbox} unread"}
        >
          Inbox
        </.chip>
        <.chip
          patch={filter_path(:invites, 1)}
          active={@filter == :invites}
          count={@counts.invites}
        >
          Invites
        </.chip>
      </nav>

      <%= if @items_empty? do %>
        <.empty_state id="notifications-empty" icon={empty_icon(@filter)} title={empty_title(@filter)}>
          {empty_message(@filter)}
        </.empty_state>
      <% else %>
        <section class="panel notif-panel" aria-label={panel_label(@filter)}>
          <%= if @filter == :invites do %>
            <div id="invitation-items" phx-update="stream" class="row-list notif-list" data-live-list>
              <.invitation_row
                :for={{dom_id, invitation} <- @streams.invitations}
                id={dom_id}
                invitation={invitation}
              />
            </div>
          <% else %>
            <div
              id="notification-items"
              phx-update="stream"
              class="row-list notif-list"
              data-live-list
            >
              <.notification_row
                :for={{dom_id, notification} <- @streams.notifications}
                id={dom_id}
                notification={notification}
                target={Map.get(@notification_targets, notification.id, :none)}
              />
            </div>
          <% end %>
        </section>
        <.pagination
          :if={@page_info.total_pages > 1}
          current_page={@page_info.current_page}
          total_pages={@page_info.total_pages}
          event_name="change_page"
        />
      <% end %>
    </Layouts.app>
    """
  end

  attr :id, :string, required: true
  attr :notification, :map, required: true
  attr :target, :any, required: true

  defp notification_row(assigns) do
    assigns = assign(assigns, :unread, is_nil(assigns.notification.read_at))

    ~H"""
    <div
      id={@id}
      class={["row", "notif-row", @unread && "unread"]}
    >
      <span class={["notif-mark", mark_color(@notification)]} aria-hidden="true"></span>
      <div class="notif-body">
        <div class="row-title">{@notification.title}</div>
        <div :if={meta_line(@notification)} class="meta">{meta_line(@notification)}</div>
      </div>
      <div
        :if={@target != :none or @unread}
        class="notif-actions"
        id={"notification-actions-#{@notification.id}"}
      >
        <span
          :if={@target == :resolved}
          id={"notification-#{@notification.id}-resolved"}
          class="notif-resolved"
        >
          Destination unavailable
        </span>
        <button
          :if={@unread}
          type="button"
          class="notif-read"
          id={"mark-notification-read-#{@notification.id}"}
          phx-click="mark_read"
          phx-value-id={@notification.id}
          phx-disable-with="Marking…"
          aria-label={"Mark #{@notification.title} as read"}
        >
          Mark read
        </button>
        <.link
          :if={match?({:available, _}, @target)}
          id={"notification-#{@notification.id}-open"}
          class="row-link"
          navigate={~p"/notifications/#{@notification.id}/open"}
          aria-label={"Open #{@notification.title}"}
        >
          <span class="sr-only">Open</span>
          <.icon name="hero-chevron-right" class="size-5" />
        </.link>
      </div>
    </div>
    """
  end

  defp resolve_targets(:inbox, notifications, user) do
    Map.new(notifications, fn notification ->
      {notification.id, Target.resolve(notification, user)}
    end)
  end

  defp resolve_targets(:invites, _invitations, _user), do: %{}

  defp resolved_target_message,
    do: "That notification destination is no longer available or you no longer have access."

  attr :id, :string, required: true
  attr :invitation, :map, required: true

  defp invitation_row(assigns) do
    ~H"""
    <div id={@id} class="row notif-row invitation-row">
      <span class="notif-mark sun" aria-hidden="true"></span>
      <div class="notif-body">
        <div class="row-title">Invitation to {@invitation.group.name}</div>
        <div class="meta">{invitation_meta_line(@invitation)}</div>
      </div>
      <div class="notif-actions" id={"invitation-actions-#{@invitation.id}"}>
        <.link
          id={"open-invitation-#{@invitation.id}"}
          class="row-link"
          navigate={~p"/invitations/#{@invitation.id}"}
          aria-label={"Open invitation to #{@invitation.group.name}"}
        >
          <span class="sr-only">Open</span>
          <.icon name="hero-chevron-right" class="size-5" />
        </.link>
      </div>
    </div>
    """
  end

  defp invitation_meta_line(%{inviter: inviter, role: role, inserted_at: at}) do
    "Invited by #{inviter.display_name} · #{invitation_role_label(role)} · #{format_time_ago(at)}"
  end

  defp invitation_role_label(:organizer), do: "Organizer"
  defp invitation_role_label(_), do: "Member"

  defp filter_blurb(:inbox),
    do: "RSVPs, group activity, and reminders from across huddlz."

  defp filter_blurb(:invites),
    do: "Things that need a response from you."

  defp panel_label(:inbox), do: "Inbox"
  defp panel_label(:invites), do: "Pending invitations"

  defp empty_icon(:inbox), do: "hero-bell"
  defp empty_icon(:invites), do: "hero-envelope"

  defp empty_title(:inbox), do: "No notifications yet"
  defp empty_title(:invites), do: "No pending invitations"

  defp empty_message(:inbox),
    do: "Reminders and group activity will appear here as they happen."

  defp empty_message(:invites),
    do: "When organizers invite you to a group, they'll show up here."

  defp mark_color(%{read_at: %DateTime{}}), do: "muted"

  defp mark_color(%{trigger: trigger}),
    do: if(trigger in @transactional_triggers, do: "warn", else: "sun")

  defp meta_line(%{description: desc, inserted_at: %DateTime{} = at})
       when is_binary(desc) and desc != "" do
    "#{shorten(desc)} · #{format_time_ago(at)}"
  end

  defp meta_line(%{inserted_at: %DateTime{} = at}), do: format_time_ago(at)
  defp meta_line(_), do: nil

  # An organizer's update can be long. The rest is on the huddl's page.
  defp shorten(text) do
    if String.length(text) > 200,
      do: (text |> String.slice(0, 199) |> String.trim_trailing()) <> "…",
      else: text
  end

  defp format_time_ago(%DateTime{} = dt) do
    diff = DateTime.diff(DateTime.utc_now(), dt, :second)

    cond do
      diff < 60 -> "just now"
      diff < 3600 -> "#{div(diff, 60)}m ago"
      diff < 86_400 -> "#{div(diff, 3600)}h ago"
      diff < 7 * 86_400 -> "#{div(diff, 86_400)}d ago"
      true -> Calendar.strftime(dt, "%b %d, %Y")
    end
  end
end
