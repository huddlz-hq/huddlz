defmodule HuddlzWeb.Layouts do
  @moduledoc """
  This module holds different layouts used by your application.
  """
  use HuddlzWeb, :html

  alias Huddlz.Accounts.User
  alias Huddlz.Admin.Impersonation
  alias HuddlzWeb.AuthReturnTo
  alias HuddlzWeb.Avatar

  embed_templates "layouts/*"

  @doc """
  Main app layout — sidebar + topbar shell wrapping the inner content.

  Reads the real `current_user` and renders an admin link when the user is
  an admin.

  Pair with `on_mount {HuddlzWeb.LiveUserAuth, :app}`, which loads the
  sidebar's `sb-org-row` groups and sets the chromeless-mode body class
  when there's no actor.
  """
  attr :flash, :map, required: true
  attr :current_user, :map, default: nil
  attr :unread_notification_count, :integer, default: 0

  attr :active, :string,
    default: nil,
    doc: "active surface key for nav highlighting (e.g. \"discover\", \"agenda\")"

  attr :active_group_slug, :string,
    default: nil,
    doc: "slug of the group currently being organized (expands its sb-org-row sub-tabs)"

  attr :active_organize_section, :atom,
    default: nil,
    values: [nil, :overview, :huddlz, :members, :social, :settings],
    doc: "active sub-tab inside an organize-group section"

  attr :active_admin_section, :atom,
    default: nil,
    values: [nil, :overview, :users, :reports, :outside],
    doc: "active sub-item under the Admin sidebar item"

  attr :open_report_count, :integer,
    default: nil,
    doc: "open account reports, shown on the Admin › Reports sub-item"

  attr :sidebar_owned_groups, :list,
    default: [],
    doc: "groups the current_user organizes — rendered as sb-org-row entries"

  attr :query, :string, default: "", doc: "current search query — prefilled in topbar input"

  attr :search_place, :list,
    default: [],
    doc: "the place a topbar search stays near, as query params"

  attr :return_to, :string,
    default: nil,
    doc: "page to come back to after the signed-out Sign in / Join huddlz links"

  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <.skip_link />
    <.impersonation_banner current_user={@current_user} />
    <%= if @current_user do %>
      <button
        type="button"
        class="nav-scrim"
        data-mobile-nav-scrim
        aria-hidden="true"
        tabindex="-1"
      ></button>
      <aside
        id="mobile-navigation-drawer"
        class="sidebar"
        data-mobile-nav-state="closed"
        aria-label="Primary navigation"
      >
        <div class="sidebar-brand">
          <.link navigate={~p"/"} aria-label="huddlz home">
            <span class="brand-text">huddlz</span>
          </.link>
          <button
            type="button"
            id="mobile-nav-close"
            class="nav-close"
            data-mobile-nav-close
            aria-label="Close navigation"
          >
            <.icon name="hero-x-mark" class="size-5" />
          </button>
        </div>

        <nav class="sb-nav">
          <.sb_item to={~p"/discover"} label="Discover" on={@active == "discover"}>
            <.stroke_icon name="search" />
          </.sb_item>
          <.sb_item to={~p"/outside"} label="Outside" on={@active == "outside"}>
            <.icon name="hero-sun" class="sb-icon" />
          </.sb_item>
          <.sb_item to={~p"/agenda"} label="Agenda" on={@active == "agenda"}>
            <.icon name="hero-list-bullet" class="sb-icon" />
          </.sb_item>
          <.sb_item to={~p"/calendar/week"} label="Calendar" on={@active == "calendar"}>
            <.stroke_icon name="calendar" />
          </.sb_item>
          <.sb_item to={~p"/groups"} label="Groups" on={@active == "groups"}>
            <.stroke_icon name="users" />
          </.sb_item>
          <.sb_item to={~p"/watch"} label="Watch" on={@active == "watch"}>
            <.icon name="hero-home" class="sb-icon" />
          </.sb_item>

          <div class="sb-orgs">
            <p :if={@sidebar_owned_groups != []} class="sb-heading">Groups you run</p>
            <%= for group <- @sidebar_owned_groups do %>
              <.link
                class={[
                  "sb-org-row",
                  @active_group_slug == group.slug && "active"
                ]}
                navigate={~p"/organize/#{group.slug}"}
                aria-current={
                  @active_group_slug == group.slug && is_nil(@active_organize_section) && "page"
                }
              >
                <span class="group-mark" aria-hidden="true">{group_initials(group.name)}</span>
                <span class="name">
                  {group.name}
                  <span :if={role = HuddlzWeb.GroupRole.label(group.viewer_role)} class="role">{role}</span>
                </span>
              </.link>
              <div :if={@active_group_slug == group.slug} class="sb-sub">
                <.sb_sub_item
                  to={~p"/organize/#{group.slug}"}
                  on={@active_organize_section == :overview}
                >
                  Overview
                </.sb_sub_item>
                <.sb_sub_item
                  to={~p"/organize/#{group.slug}/huddlz"}
                  on={@active_organize_section == :huddlz}
                >
                  Huddlz
                </.sb_sub_item>
                <.sb_sub_item
                  to={~p"/organize/#{group.slug}/members"}
                  on={@active_organize_section == :members}
                >
                  Members
                </.sb_sub_item>
                <.sb_sub_item
                  to={~p"/organize/#{group.slug}/social"}
                  on={@active_organize_section == :social}
                >
                  Social
                </.sb_sub_item>
                <.sb_sub_item
                  :if={group.owner_id == @current_user.id}
                  to={~p"/organize/#{group.slug}/settings"}
                  on={@active_organize_section == :settings}
                >
                  Group settings
                </.sb_sub_item>
              </div>
            <% end %>
            <.link class="sb-org-row create" navigate={~p"/groups/new"}>
              <div class="plus-mark">+</div>
              <span class="name">Create a group</span>
            </.link>
          </div>
        </nav>

        <div class="sb-account">
          <.sb_item to={~p"/profile"} label="Profile" on={@active == "profile"}>
            <.stroke_icon name="user" />
          </.sb_item>
          <.sb_item to={~p"/stickers"} label="Stickers" on={@active == "stickers"}>
            <.icon name="hero-face-smile" class="sb-icon" />
          </.sb_item>
          <.sb_item
            to={~p"/profile/notifications"}
            label="Email settings"
            on={@active == "preferences"}
          >
            <.icon name="hero-envelope" class="sb-icon" />
          </.sb_item>
          <.sb_item
            :if={match?(%{confirmed_at: %DateTime{}}, @current_user)}
            to={~p"/profile/api-keys"}
            label="API keys"
            on={@active == "api_keys"}
          >
            <.icon name="hero-key" class="size-[18px]" />
          </.sb_item>
          <.sb_item to={~p"/help"} label="Help" on={@active == "help"}>
            <.stroke_icon name="help" />
          </.sb_item>
          <.link
            id="sign-out-link"
            class="sb-item"
            href={~p"/sign-out"}
            method="delete"
            aria-label="Sign out"
          >
            <.icon name="hero-arrow-right-start-on-rectangle" class="size-[18px]" />
            <span class="label">Sign out</span>
          </.link>
          <%= if User.admin?(@current_user) do %>
            <.sb_item
              to={~p"/admin"}
              label="Admin"
              on={@active == "admin"}
              current={@active == "admin" && is_nil(@active_admin_section)}
            >
              <.stroke_icon name="shield" />
            </.sb_item>
            <div :if={@active == "admin"} class="sb-sub">
              <.sb_sub_item to={~p"/admin"} on={@active_admin_section == :overview}>
                Overview
              </.sb_sub_item>
              <.sb_sub_item to={~p"/admin/users"} on={@active_admin_section == :users}>
                Users
              </.sb_sub_item>
              <.sb_sub_item to={~p"/admin/reports"} on={@active_admin_section == :reports}>
                Reports
                <span :if={@open_report_count && @open_report_count > 0} class="sb-sub-count">
                  {@open_report_count}
                </span>
              </.sb_sub_item>
              <.sb_sub_item to={~p"/admin/outside"} on={@active_admin_section == :outside}>
                Outside
              </.sb_sub_item>
            </div>
          <% end %>
        </div>

        <.link id="sidebar-user" class="sb-user" navigate={~p"/profile"} aria-label="View profile">
          <.sb_user_avatar user={@current_user} />
          <div class="who">
            <div class="name">{display_name(@current_user)}</div>
            <div class="role">{@current_user.email}</div>
          </div>
        </.link>
      </aside>
    <% end %>

    <div class="main" data-mobile-nav-background>
      <header class="content-topbar">
        <%= if @current_user do %>
          <button
            type="button"
            id="mobile-nav-trigger"
            class="nav-trigger"
            data-mobile-nav-trigger
            aria-label="Open navigation"
            aria-controls="mobile-navigation-drawer"
            aria-expanded="false"
          >
            <.stroke_icon name="bars" />
          </button>
        <% else %>
          <.link class="topbar-brand" navigate={~p"/"} aria-label="huddlz home">
            <span class="brand-text">huddlz</span>
          </.link>
        <% end %>
        <form class="topbar-search" action="/discover" method="get" role="search">
          <span class="lead-key" aria-hidden="true">/</span>
          <input
            type="search"
            name="q"
            aria-label="Search huddlz"
            placeholder="Search huddlz"
            value={@query}
          />
          <input :for={{name, value} <- @search_place} type="hidden" name={name} value={value} />
        </form>
        <div class="content-actions">
          <%= if @current_user do %>
            <.theme_menu current={theme_current(@current_user)} />
            <.link
              id="notification-nav-link"
              class={["icon-pill", @active == "notifications" && "active"]}
              navigate={~p"/notifications"}
              aria-label={notification_label(@unread_notification_count)}
              aria-current={@active == "notifications" && "page"}
            >
              <.stroke_icon name="bell" size="16" />
              <span
                :if={@unread_notification_count > 0}
                id="notification-nav-badge"
                class="notification-badge"
                data-live-count
                aria-hidden="true"
              >
                {compact_notification_count(@unread_notification_count)}
              </span>
            </.link>
          <% else %>
            <.link class="btn-secondary" navigate={AuthReturnTo.path(~p"/sign-in", @return_to)}>Sign in</.link>
            <.link class="btn-primary" navigate={AuthReturnTo.path(~p"/register", @return_to)}>Join huddlz</.link>
          <% end %>
        </div>
      </header>

      <main id="main-content" class="content-body" tabindex="-1">
        <.flash_group flash={@flash} />
        <.confirmation_reminder current_user={@current_user} />
        <.workspace_switch
          :for={group <- @sidebar_owned_groups}
          :if={@active_organize_section && @active_group_slug == group.slug}
          group={group}
        />
        {render_slot(@inner_block)}
      </main>
    </div>
    """
  end

  attr :to, :string, required: true
  attr :label, :string, required: true
  attr :on, :boolean, required: true, doc: "the page belongs to this part of the app"
  attr :current, :any, default: nil, doc: "whether it is the page itself, when that differs"
  slot :inner_block, required: true, doc: "the item's icon"

  defp sb_item(assigns) do
    ~H"""
    <.link
      class={["sb-item", @on && "active"]}
      navigate={@to}
      aria-current={if(is_nil(@current), do: @on, else: @current) && "page"}
    >
      {render_slot(@inner_block)}
      <span class="label">{@label}</span>
    </.link>
    """
  end

  attr :group, :map, required: true

  # On a phone the side menu is out of sight, and with it which group this is.
  defp workspace_switch(assigns) do
    ~H"""
    <button
      type="button"
      class="workspace-switch"
      data-mobile-nav-trigger
      aria-controls="mobile-navigation-drawer"
      aria-expanded="false"
    >
      <span class="group-mark" aria-hidden="true">{group_initials(@group.name)}</span>
      <span class="name">{@group.name}</span>
      <span class="hint">Sections</span>
      <.icon name="hero-chevron-down" class="size-4" />
    </button>
    """
  end

  attr :to, :string, required: true
  attr :on, :boolean, required: true
  slot :inner_block, required: true

  defp sb_sub_item(assigns) do
    ~H"""
    <.link class={["sb-sub-item", @on && "active"]} navigate={@to} aria-current={@on && "page"}>
      {render_slot(@inner_block)}
    </.link>
    """
  end

  attr :current_user, :map, default: nil

  # An unconfirmed account is reminded at the top of every page until the
  # address is confirmed or the reminder is hidden for the session. Both
  # buttons post to the confirmation controller and come back here.
  def confirmation_reminder(assigns) do
    assigns = assign(assigns, :reminded, reminded(assigns.current_user))

    ~H"""
    <div
      :if={@reminded}
      id="confirmation-reminder"
      class="page-reminder"
      role="region"
      aria-label="Email confirmation"
    >
      <.icon name="hero-envelope" class="size-5 reminder-icon" />
      <p class="reminder-copy">
        <strong>Confirm your email.</strong>
        We sent a link to <strong>{@current_user.email}</strong>. Look in your inbox and junk folder.
        Huddl reminders and group updates wait until it's confirmed.
      </p>
      <div class="reminder-actions">
        <.form for={%{}} action={~p"/account/confirmation/resend"} method="post">
          <button type="submit" class="btn-secondary reminder-resend">Resend email</button>
        </.form>
        <.form for={%{}} action={~p"/account/confirmation/hide"} method="post">
          <button
            type="submit"
            class="reminder-hide"
            title="Hide until next time"
            aria-label="Hide until next time"
          >
            <.icon name="hero-x-mark" class="size-4" />
          </button>
        </.form>
      </div>
    </div>
    """
  end

  attr :action, :string, required: true

  def confirmation_required(assigns) do
    ~H"""
    <p role="status" class="text-sm leading-relaxed">
      Confirm your email before you {@action}.
      <.link navigate={~p"/profile"} class="underline">Resend the email</.link>
    </p>
    """
  end

  defp reminded(%User{confirmed_at: nil, __metadata__: metadata}),
    do: is_nil(metadata[:impersonation]) and metadata[:confirmation_reminder_hidden] != true

  defp reminded(_user), do: false

  attr :current, :atom, required: true, values: [:system, :light, :dark]

  # A native popover: the trigger's `popovertarget` opens it, each option's
  # `popovertargetaction="hide"` closes it on pick, and the browser handles
  # Escape, click-away and returning focus to the trigger.
  defp theme_menu(assigns) do
    {_value, label, icon, _hint} = List.keyfind!(theme_options(), assigns.current, 0)
    assigns = assign(assigns, label: label, icon: icon)

    ~H"""
    <button
      type="button"
      id="theme-menu-trigger"
      class="icon-pill"
      popovertarget="theme-menu"
      aria-label={"Appearance: #{@label}"}
      title="Appearance"
    >
      <.icon name={@icon} class="size-4" />
    </button>
    <div id="theme-menu" class="theme-menu" popover="auto" role="menu" aria-label="Appearance">
      <div class="theme-menu-title" aria-hidden="true">Appearance</div>
      <button
        :for={{value, label, icon, hint} <- theme_options()}
        type="button"
        class="theme-option"
        role="menuitemradio"
        aria-checked={to_string(@current == value)}
        phx-click="set_theme"
        phx-value-theme={value}
        popovertarget="theme-menu"
        popovertargetaction="hide"
      >
        <.icon name={icon} class="size-4 theme-option-icon" />
        <span class="theme-option-text">
          <span class="theme-option-label">{label}</span>
          <span class="theme-option-hint">{hint}</span>
        </span>
        <.icon :if={@current == value} name="hero-check" class="size-4 theme-option-check" />
      </button>
    </div>
    """
  end

  defp theme_options do
    [
      {:system, "System", "hero-computer-desktop", "Follows your device"},
      {:light, "Light", "hero-sun", "Always light"},
      {:dark, "Dark", "hero-moon", "Always dark"}
    ]
  end

  defp theme_current(%{theme_preference: theme}) when theme in [:light, :dark], do: theme
  defp theme_current(_user), do: :system

  defp notification_label(0), do: "Notifications"

  defp notification_label(count),
    do: "Notifications, #{count} unread"

  defp compact_notification_count(count) when count > 99, do: "99+"
  defp compact_notification_count(count), do: count

  attr :current_user, :map, default: nil

  def impersonation_banner(assigns) do
    assigns = assign(assigns, :impersonation, impersonation(assigns.current_user))

    ~H"""
    <div
      :if={@impersonation}
      id="impersonation-bar"
      class="impersonation-bar"
      role="region"
      aria-label="Impersonation"
    >
      <span class="impersonation-who">
        Viewing huddlz as <strong>{@impersonation.user.display_name}</strong>
        ({@impersonation.user.email}). Only the account holder can report or block people.
      </span>
      <.form for={%{}} action={~p"/admin/impersonations/current"} method="delete">
        <button type="submit" class="impersonation-stop">
          Stop viewing as {@impersonation.user.display_name}
        </button>
      </.form>
    </div>
    """
  end

  def impersonation_layout(assigns) do
    ~H"""
    <.impersonation_banner current_user={assigns[:current_user]} />
    {@inner_content}
    """
  end

  @doc """
  The first Tab stop on a page: a link past the navigation to the element
  with id `main-content`, which each page shell marks with `tabindex="-1"`
  so the browser moves focus there. Hidden until it has focus.
  """
  def skip_link(assigns) do
    ~H"""
    <a href="#main-content" class="skip-link">
      Skip to main content <.icon name="hero-arrow-right" class="size-4" />
    </a>
    """
  end

  @doc """
  V3 auth shell — chromeless wrapper used by `/sign-in`, `/register`, `/reset`,
  and `/reset/:token`. Renders the brand topbar, the flash group, and an
  `auth-frame` container around the inner content.

  Pair with `assign(socket, :body_class, "is-auth")` in the LiveView's
  `mount/3` so the v3 auth styles in `app.css` take effect.
  """
  attr :current_user, :map, default: nil
  attr :flash, :map, required: true
  slot :inner_block, required: true

  def auth_shell(assigns) do
    ~H"""
    <.skip_link />
    <.impersonation_banner current_user={@current_user} />
    <Layouts.flash_group flash={@flash} />

    <div class="auth-shell">
      <header class="auth-topbar">
        <.link navigate={~p"/"}>
          <span class="brand-text">huddlz</span>
        </.link>
      </header>

      <main id="main-content" class="auth-frame" tabindex="-1">
        {render_slot(@inner_block)}
      </main>
    </div>
    """
  end

  @doc """
  Check or warn circle inside `.icon-mark` — used by auth-state success
  and expired/invalid blocks.
  """
  attr :name, :string, required: true, values: ~w(check warn)

  def auth_state_icon(assigns) do
    ~H"""
    <.stroke_icon name={@name} size="22" stroke={if @name == "check", do: "2", else: "1.8"} />
    """
  end

  defp display_name(%{display_name: name}) when is_binary(name) and name != "", do: name
  defp display_name(%{email: email}) when is_binary(email), do: email
  defp display_name(_), do: "Account"

  attr :user, :map, required: true

  defp sb_user_avatar(assigns) do
    ~H"""
    <img
      :if={url = Avatar.picture_url(@user)}
      class="avatar"
      src={url}
      alt=""
      aria-hidden="true"
    />
    <span :if={!Avatar.picture_url(@user)} class="avatar" aria-hidden="true">
      {Avatar.initials(@user)}
    </span>
    """
  end

  @doc """
  Shows the flash group with standard titles and content.
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} class="flash-group" aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.connection_flash id="client-error" title={gettext("We can't find the internet")}>
        {gettext("Attempting to reconnect")}
      </.connection_flash>
      <.connection_flash id="server-error" title={gettext("Something went wrong!")}>
        {gettext("Hang in there while we get back on track")}
      </.connection_flash>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  slot :inner_block, required: true

  # An open page is marked with the kind of error it has, and only that
  # message answers.
  defp connection_flash(assigns) do
    assigns = assign(assigns, :when_mine, ".phx-#{assigns.id} ##{assigns.id}")

    ~H"""
    <.flash
      id={@id}
      kind={:error}
      title={@title}
      phx-disconnected={
        show(%JS{}, @when_mine, "grid") |> JS.remove_attribute("hidden", to: @when_mine)
      }
      phx-connected={hide("##{@id}") |> JS.set_attribute({"hidden", ""})}
      hidden
    >
      {render_slot(@inner_block)}
      <.icon name="hero-arrow-path" class="ml-1 h-3 w-3 motion-safe:animate-spin" />
    </.flash>
    """
  end

  # The browser session and LiveView mount attach an active record to the user.
  # Rejected sessions carry nil and render without an impersonation bar.
  defp impersonation(
         %User{__metadata__: %{impersonation: %Impersonation{} = impersonation}} = user
       ) do
    %{impersonation | user: %{impersonation.user | display_name: user.display_name}}
  end

  defp impersonation(_user), do: nil
end
