defmodule HuddlzWeb.GroupLive.Show do
  @moduledoc """
  LiveView for displaying a group's details, members, and huddlz.
  """
  use HuddlzWeb, :live_view

  import HuddlzWeb.Components.HuddlCalendar
  import HuddlzWeb.Components.ListingCards, only: [huddl_card: 1, member_count_label: 1]
  import HuddlzWeb.GroupUpdates
  import HuddlzWeb.Live.Helpers.ParamHelpers
  import HuddlzWeb.LiveUserAuth, only: [refresh_sidebar_groups: 1]
  import HuddlzWeb.Moments
  import HuddlzWeb.ReportAccount, only: [report_menu: 1, report_account_dialog: 1]

  alias Huddlz.Accounts.ConfirmationDestination
  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.{GroupLocation, GroupMember, Huddl}
  alias Huddlz.Storage.GroupImages
  alias HuddlzWeb.AuthReturnTo
  alias HuddlzWeb.Avatar
  alias HuddlzWeb.HuddlSchedule
  alias HuddlzWeb.JoinSourceTag
  alias HuddlzWeb.Layouts
  alias HuddlzWeb.Live.Helpers.BrowserTimeZone
  alias HuddlzWeb.MetaHelpers
  alias HuddlzWeb.ReportAccount
  alias Plug.Conn.Query

  on_mount {HuddlzWeb.LiveUserAuth, :app}
  on_mount HuddlzWeb.ReportAccount
  on_mount {HuddlzWeb.LiveUserAuth, {:participation, ~w(join_group leave_group watch_group)}}

  @member_grid_visible 7
  @huddlz_per_page 10
  @group_loads [
    :current_image_url,
    :member_count,
    :viewer_role,
    owner: [:current_profile_picture_url]
  ]
  @huddl_loads [:status, :rsvp_count, :visible_virtual_link, :display_image_url, :group]
  @calendar_loads [:status, :display_image_url, :group, :organized_by_me, :attendance_state]

  @impl true
  def mount(_params, session, socket) do
    time_zone = BrowserTimeZone.for_socket(socket)

    {:ok,
     socket
     |> assign(:time_zone, time_zone)
     |> assign(:today, today(time_zone))
     |> assign(:leave_dialog_open, false)
     |> assign(:session, session)
     |> assign(:join_source, nil)
     |> assign(:members_visible?, false)
     |> assign(:member_grid_extras, 0)
     |> assign(:all_members?, false)
     |> assign(:huddl_count, 0)
     |> stream(:member_grid, [])
     |> stream(:huddlz, [])}
  end

  # A tagged link followed without a page load, as the notifications row is.
  # The page is loaded afresh so that JoinSourceTag can move the tag from the
  # address into the session.
  @impl true
  def handle_params(%{"from" => _tag}, uri, socket) do
    %URI{path: path, query: query} = URI.parse(uri)
    {:noreply, redirect(socket, to: path <> "?" <> query)}
  end

  def handle_params(%{"slug" => slug} = params, _, socket) do
    user = socket.assigns.current_user

    case get_group_by_slug(slug, user) do
      {:ok, group} ->
        ConfirmationDestination.remember(user, ~p"/groups/#{slug}")
        tab = group_tab(group, params)
        page = if tab == "past", do: parse_page(params["page"]), else: 1
        month = parse_month(params["month"], socket.assigns.today)

        socket =
          socket
          |> follow_group_and_huddlz(group)
          |> assign_join_source(slug)
          |> assign(:active_tab, tab)
          |> assign(:past_page, page)
          |> assign(:past_total_pages, 1)
          |> assign(:month, month)
          |> assign(:open_day, open_day(params["day"], month))
          |> assign_group(group)

        if tab == "past" and page > socket.assigns.past_total_pages do
          {:noreply,
           push_patch(socket, to: group_page_path(group, tab, socket.assigns.past_total_pages))}
        else
          {:noreply, socket}
        end

      {:error, _reason} ->
        not_found!()
    end
  end

  @impl true
  def handle_info({:huddl_changed, _huddl_id}, socket) do
    skip_waiting_huddl_changes()
    {:noreply, refresh_huddlz(socket)}
  end

  def handle_info({change, _group_id}, socket)
      when change in [:group_changed, :group_membership_changed] do
    {:noreply, refresh_group(socket)}
  end

  def handle_info(:moment_passed, socket) do
    socket = assign(socket, :today, today(socket.assigns.time_zone))
    {:noreply, refresh_huddlz(socket)}
  end

  # Decided once, as the page loads: a page that stays open keeps its source
  # however long the person takes. JoinSourceTag explains the session side.
  defp assign_join_source(%{assigns: %{join_source: nil}} = socket, slug) do
    source = JoinSourceTag.source_for(socket.assigns.session, slug) || :group_page
    assign(socket, :join_source, source)
  end

  defp assign_join_source(socket, _slug), do: socket

  # Where sign-in sends the person back to. A tag that came with the visit
  # goes along, so signing in on the way does not lose where the join began.
  defp with_join_source(path, :group_page), do: path

  defp with_join_source(path, source) do
    uri = URI.parse(path)
    query = uri.query |> to_string() |> Query.decode() |> Map.put("from", source)
    URI.to_string(%{uri | query: Query.encode(query)})
  end

  defp refresh_group(socket) do
    %{group: shown, current_user: user} = socket.assigns

    case Communities.get_visible_group(shown.id, actor: user, load: @group_loads) do
      {:ok, group} when group.slug != shown.slug or group.archived_at != shown.archived_at ->
        socket
        |> refresh_sidebar_groups()
        |> push_patch(to: current_path(socket.assigns, group), replace: true)

      {:ok, group} ->
        assign_group(socket, group)

      {:error, error} ->
        if unavailable?(error), do: group_not_found(socket), else: socket
    end
  end

  # The group and everything on the page that depends on the viewer's place in it.
  defp assign_group(socket, group) do
    user = socket.assigns.current_user
    membership = current_user_membership(group, user)
    open? = is_nil(group.archived_at)
    in_group = %{group_id: group.id}
    can_leave? = can_leave?(membership, user)
    path = group_page_path(group, socket.assigns.active_tab, socket.assigns.past_page)
    meta = %{group_meta(group) | url: unverified_url(HuddlzWeb.Endpoint, path)}

    socket
    |> assign(:group, group)
    |> assign(:page_title, group.name)
    |> assign(:meta, meta)
    |> assign(:canonical_url, if(group.is_public && open?, do: meta.url))
    |> assign(:is_member, !is_nil(membership))
    |> assign(:can_edit_group, open? && Ash.can?({group, :update_details}, user))
    |> assign(:can_manage_locations, open? && Ash.can?({GroupLocation, :create, in_group}, user))
    |> assign(:can_create_huddl, open? && Ash.can?({Huddl, :create, in_group}, user))
    |> assign(:can_join_group, open? && Ash.can?({GroupMember, :join_group, in_group}, user))
    |> assign(:can_leave_group, can_leave?)
    |> assign(:leave_dialog_open, can_leave? && socket.assigns.leave_dialog_open)
    |> assign(:watch, get_watch(group, user, membership))
    |> assign_member_grid(membership && get_members(group, user))
    |> refresh_huddlz()
  end

  defp can_leave?(nil, _user), do: false
  # Owners cannot leave their own group — the action validation enforces this even
  # for admins (whose policy bypass otherwise tells Ash.can? "yes"). Short-circuit
  # so the button never renders for an owner row.
  defp can_leave?(%{role: :owner}, _user), do: false
  defp can_leave?(membership, user), do: Ash.can?({membership, :leave_group}, user)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      return_to={with_join_source(@auth_return_to, @join_source)}
      unread_notification_count={@unread_notification_count}
      sidebar_owned_groups={@sidebar_owned_groups}
      active="discover"
    >
      <HuddlzWeb.StructuredData.group group={@group} url={@canonical_url} />
      <div class="huddl-frame group-frame">
        <div class="huddl-main">
          <header id="group-detail-hero" class="hero group-hero">
            <div class="hero-media">
              <.group_cover
                id={"group-detail-cover-#{@group.id}"}
                group={@group}
                variant={:hero}
              />
            </div>
            <div class="hero-content">
              <.pill variant={if @group.is_public, do: :sun, else: :warn}>
                {if @group.is_public, do: "Public group", else: "Private group"}
              </.pill>
              <h1><span data-live-text>{@group.name}</span></h1>
              <div
                :if={@group.archived_at}
                id="group-archived-banner"
                class="panel mt-4"
                role="status"
              >
                <h2>This group is archived</h2>
                <p>Members keep access to the group's history. New activity is closed.</p>
                <.link
                  :if={
                    @current_user &&
                      @group.owner_id == @current_user.id
                  }
                  navigate={~p"/organize/#{@group.slug}/settings"}
                  class="btn-secondary mt-3"
                >Group settings</.link>
              </div>
              <div class="meta group-hero-meta">
                <span :if={@group.location} class="meta-item group-hero-location">
                  <.icon name="hero-map-pin" class="size-4" />
                  <span data-live-text>{@group.location}</span>
                </span>
                <span :if={@group.member_count > 0} class="meta-item">
                  <.icon name="hero-users" class="size-4" />
                  <span data-live-count>{member_count_label(@group.member_count)}</span>
                </span>
              </div>
            </div>
          </header>

          <div class="huddl-intro prose">
            <%= if @group.description do %>
              <p :for={paragraph <- description_paragraphs(@group.description)}>{paragraph}</p>
            <% else %>
              <p>No description provided.</p>
            <% end %>
          </div>
        </div>

        <aside class="group-side">
          <div class="huddl-side group-side-actions">
            <.button
              :if={is_nil(@current_user) and @group.is_public and is_nil(@group.archived_at)}
              variant={:primary}
              navigate={
                AuthReturnTo.path(~p"/sign-in", with_join_source(@auth_return_to, @join_source))
              }
            >
              Sign in to join
            </.button>
            <%= if @current_user do %>
              <div class="side-actions">
                <Layouts.confirmation_required :if={is_nil(@current_user.confirmed_at)} action="join" />
                <div :if={role_pill(assigns)} class="role-pill">
                  <.pill variant={:sun}>{role_pill(assigns)}</.pill>
                </div>
                <.button
                  :if={@can_create_huddl}
                  variant={:primary}
                  class="side-actions-primary"
                  navigate={~p"/groups/#{@group.slug}/huddlz/new"}
                >
                  <.icon name="hero-plus" class="size-4" /> Schedule a huddl
                </.button>
                <div :if={@can_edit_group or @can_manage_locations} class="side-actions-row">
                  <.button
                    :if={@can_edit_group}
                    variant={:secondary}
                    navigate={~p"/organize/#{@group.slug}/settings"}
                  >
                    Group settings
                  </.button>
                  <.button
                    :if={@can_manage_locations}
                    variant={:secondary}
                    navigate={~p"/groups/#{@group.slug}/locations"}
                  >
                    Address book
                  </.button>
                </div>
                <.button
                  :if={!@is_member and @can_join_group}
                  variant={:primary}
                  class="side-actions-primary"
                  phx-click="join_group"
                  phx-disable-with="Joining..."
                >
                  Join group
                </.button>
                <%= if !@is_member and @can_join_group do %>
                  <.button
                    id="watch-button"
                    variant={:secondary}
                    phx-click={if @watch, do: "unwatch_group", else: "watch_group"}
                  >
                    <.icon :if={!@watch} name="hero-home" class="size-4" />
                    {if @watch, do: "Stop watching", else: "Watch"}
                  </.button>
                  <p :if={!@watch} class="side-actions-note">
                    Not sure yet? Watch to see what they've got coming up. They won't know.
                  </p>
                  <p :if={@watch} class="side-actions-note">
                    See what's coming up in your <.link navigate={~p"/watch"}>Neighborhood watch</.link>.
                  </p>
                <% end %>
                <.button
                  :if={@can_leave_group}
                  variant={:muted}
                  phx-click={JS.push_focus() |> JS.push("open_leave_dialog")}
                >
                  Leave group
                </.button>
              </div>
            <% end %>
          </div>

          <div class="huddl-side group-side-more">
            <div class="huddl-side-section">
              <h3>Share</h3>
              <.share_actions
                id="share-group-modal"
                url={@meta.url}
                title={@page_title}
                public?={not is_nil(@canonical_url)}
              />
            </div>

            <div class="huddl-side-section">
              <h3>Members</h3>
              <%= if @members_visible? do %>
                <div class="member-grid compact">
                  <div id="member-grid" class="contents" phx-update="stream" data-live-list>
                    <div
                      :for={{id, entry} <- @streams.member_grid}
                      id={id}
                      class="member-mini"
                    >
                      <%= if entry.reportable do %>
                        <button
                          type="button"
                          id={"member-menu-#{entry.id}-trigger"}
                          class="member-mark-button"
                          popovertarget={"member-menu-#{entry.id}"}
                          aria-label={"Options for #{entry.member.display_name}"}
                          aria-haspopup="menu"
                        >
                          <.grid_mark entry={entry} />
                        </button>
                        <.report_menu
                          id={"member-menu-#{entry.id}"}
                          name={entry.member.display_name}
                          user_id={entry.member.id}
                          source={{:group, @group.id}}
                        />
                      <% else %>
                        <.grid_mark entry={entry} />
                      <% end %>
                    </div>
                  </div>
                  <div :if={@member_grid_extras > 0} class="member-mini">
                    <button
                      type="button"
                      class="member-mark-button"
                      phx-click="show_all_members"
                      aria-label={
                        ngettext(
                          "Show 1 more member",
                          "Show %{count} more members",
                          @member_grid_extras
                        )
                      }
                    >
                      <div class="member-mark m4">+{@member_grid_extras}</div>
                    </button>
                  </div>
                </div>
              <% else %>
                <div class="member-grid-empty muted">
                  <%= if @current_user do %>
                    Only members can see who's in this group.
                  <% else %>
                    Sign in to see who's in this group.
                  <% end %>
                </div>
              <% end %>
            </div>
          </div>
        </aside>

        <section class="huddl-rest group-huddlz" aria-labelledby="group-huddlz-title">
          <div class="list-head">
            <h2 id="group-huddlz-title">Huddlz</h2>
            <nav class="filters" aria-label="Huddl timeframe">
              <.link
                :if={is_nil(@group.archived_at)}
                id="group-huddlz-upcoming"
                patch={group_page_path(@group, "upcoming", 1)}
                aria-current={@active_tab == "upcoming" && "page"}
                class={["chip", @active_tab == "upcoming" && "is-active"]}
              >
                Upcoming
              </.link>
              <.link
                id="group-huddlz-past"
                patch={group_page_path(@group, "past", 1)}
                aria-current={@active_tab == "past" && "page"}
                class={["chip", @active_tab == "past" && "is-active"]}
              >
                {if @group.archived_at, do: "History", else: "Past"}
              </.link>
              <.link
                :if={is_nil(@group.archived_at)}
                id="group-huddlz-calendar"
                patch={calendar_path(@group, @today, @today)}
                aria-current={@active_tab == "calendar" && "page"}
                class={["chip", @active_tab == "calendar" && "is-active"]}
              >
                Calendar
              </.link>
            </nav>
          </div>

          <%= if @active_tab == "calendar" do %>
            <.group_calendar
              group={@group}
              month={@month}
              today={@today}
              entries={@calendar_entries}
              open_day={@open_day}
            />
          <% else %>
            <div id="group-huddl-grid" class="grid two" phx-update="stream" data-live-list>
              <.huddl_card
                :for={{id, huddl} <- @streams.huddlz}
                id={id}
                huddl={huddl}
                cover_id={"group-huddl-card-cover-#{huddl.id}"}
              />
            </div>
            <.empty_state
              :if={@huddl_count == 0}
              id="group-huddl-grid-empty"
              icon={if @active_tab == "upcoming", do: "hero-calendar", else: "hero-clock"}
              title={if @active_tab == "upcoming", do: "Nothing scheduled", else: "No past huddlz"}
            >
              {empty_huddlz_message(@active_tab, @can_create_huddl)}
            </.empty_state>
            <.pagination
              :if={@active_tab == "past" && @past_total_pages > 1}
              current_page={@past_page}
              total_pages={@past_total_pages}
              id="group-archive-pagination"
              page_path={&group_page_path(@group, "past", &1)}
            />
          <% end %>
        </section>
      </div>

      <.share_modal id="share-group-modal" url={@meta.url} label="group" />
      <.report_account_dialog :if={@report} report={@report} />

      <.confirm_dialog
        :if={@leave_dialog_open}
        id="leave-group-dialog"
        icon="hero-arrow-right-start-on-rectangle"
        icon_class="size-5"
        title={"Leave #{@group.name}?"}
        on_cancel="cancel_leave_group"
        cancel_id="leave-group-dialog-cancel"
        cancel_label="Cancel"
        confirm_label="Yes, leave group"
        phx-click="leave_group"
        phx-disable-with="Leaving..."
      >
        <p>Leaving this group will:</p>
        <ul class="leave-confirm-list">
          <li>
            <.icon name="hero-user-group" class="size-4" />
            <span>Remove you from the <strong>member roster</strong></span>
          </li>
          <li>
            <.icon name="hero-rectangle-stack" class="size-4" />
            <span>Remove this group from <strong>Groups</strong></span>
          </li>
          <li>
            <.icon name="hero-bell-slash" class="size-4" />
            <span>Stop <strong>notifications</strong> about its new huddlz</span>
          </li>
        </ul>
        <p class="leave-confirm-note">
          You'll give up your spots at members-only huddlz and keep the rest.
          You can rejoin later if the group is public or you receive another invitation.
        </p>
      </.confirm_dialog>
    </Layouts.app>
    """
  end

  attr :group, :map, required: true
  attr :month, Date, required: true
  attr :today, Date, required: true
  attr :entries, :list, required: true
  attr :open_day, :any, required: true

  defp group_calendar(assigns) do
    ~H"""
    <div>
      <div class="cal-toolbar">
        <.period_nav
          previous={calendar_path(@group, Date.shift(@month, month: -1), @today)}
          today={calendar_path(@group, @today, @today)}
          next={calendar_path(@group, Date.shift(@month, month: 1), @today)}
          unit="month"
        />
        <div class="cal-month-title">
          <span class="cal-month-name">{format_month(@month)}</span>
          <span class="cal-month-count">
            {@entries |> Enum.count(&in_month?(&1.calendar_date, @month)) |> format_count()}
          </span>
        </div>
      </div>
      <.month_grid
        entries={@entries}
        focus_month={@month}
        today={@today}
        open_day={@open_day}
        day_path={&calendar_day_path(@group, @month, &1)}
      />
      <.day_panel
        :if={@open_day}
        day={@open_day}
        entries={Enum.filter(@entries, &(&1.calendar_date == @open_day))}
        today={@today}
        close={calendar_path(@group, @month, @today)}
      />
      <.calendar_legend items={legend_items(@entries, @today)} />
    </div>
    """
  end

  defp refresh_huddlz(%{assigns: %{active_tab: "calendar"}} = socket) do
    %{month: month, time_zone: time_zone} = socket.assigns
    days = month_grid_window(month)

    entries =
      socket.assigns.group.id
      |> Communities.group_calendar!(days.first, days.last,
        actor: socket.assigns.current_user,
        load: @calendar_loads
      )
      |> Enum.map(&calendar_entry(&1, time_zone))

    socket
    |> assign(:calendar_entries, entries)
    |> wake_at([end_of_day(time_zone) | countdowns(entries)])
  end

  defp refresh_huddlz(%{assigns: %{active_tab: "past", past_page: page}} = socket) do
    %{results: huddlz, count: count} =
      Communities.get_past_group_huddlz!(socket.assigns.group.id,
        actor: socket.assigns.current_user,
        query: [sort: [starts_at: :desc, id: :desc]],
        page: [limit: @huddlz_per_page, offset: (page - 1) * @huddlz_per_page, count: true],
        load: @huddl_loads
      )

    socket
    |> stream_huddlz(huddlz)
    |> assign(:past_total_pages, page_info(count, page, @huddlz_per_page).total_pages)
  end

  defp refresh_huddlz(socket) do
    page =
      Communities.get_group_huddlz!(socket.assigns.group.id,
        actor: socket.assigns.current_user,
        page: [limit: @huddlz_per_page],
        load: @huddl_loads
      )

    stream_huddlz(socket, page.results)
  end

  defp stream_huddlz(socket, huddlz) do
    socket
    |> assign(:huddl_count, length(huddlz))
    |> stream(:huddlz, huddlz, reset: true)
    |> wake_at(starts_and_ends(huddlz))
  end

  # On the day it is where it happens, as on its card, whatever the viewer's clock says.
  defp calendar_entry(huddl, time_zone) do
    roles = [
      hosting: huddl.organized_by_me,
      attending: huddl.attendance_state == "confirmed",
      waitlisted: huddl.attendance_state == "waitlisted"
    ]

    %{
      huddl: huddl,
      roles: for({role, true} <- roles, into: MapSet.new(), do: role),
      calendar_date: huddl |> HuddlSchedule.local_starts_at() |> DateTime.to_date(),
      calendar_starts_at: DateTime.shift_zone!(huddl.starts_at, time_zone)
    }
    |> put_countdown()
  end

  defp calendar_path(group, month, today) do
    month = month |> Date.beginning_of_month() |> month_param(today)
    params = if month, do: [tab: "calendar", month: month], else: [tab: "calendar"]
    ~p"/groups/#{group.slug}?#{params}"
  end

  # Names this month too: it may be another one where the link is followed.
  defp calendar_day_path(group, month, day) do
    params = [tab: "calendar", month: Calendar.strftime(month, "%Y-%m"), day: to_string(day)]
    ~p"/groups/#{group.slug}?#{params}"
  end

  defp group_page_path(group, "past", page) when page > 1,
    do: ~p"/groups/#{group.slug}?#{[tab: "past", page: page]}"

  defp group_page_path(group, "past", _page), do: ~p"/groups/#{group.slug}?#{[tab: "past"]}"
  defp group_page_path(group, _tab, _page), do: ~p"/groups/#{group.slug}"

  # Where the page stays when its group changes address or is archived.
  defp current_path(%{active_tab: "calendar", open_day: nil} = assigns, group),
    do: calendar_path(group, assigns.month, assigns.today)

  defp current_path(%{active_tab: "calendar"} = assigns, group),
    do: calendar_day_path(group, assigns.month, assigns.open_day)

  defp current_path(assigns, group),
    do: group_page_path(group, assigns.active_tab, assigns.past_page)

  # Only the days on show can be open.
  defp open_day(param, month) do
    day = parse_date(param)
    if day && day in month_grid_window(month), do: day
  end

  @impl true
  def handle_event("switch_tab", %{"tab" => tab}, socket) do
    {:noreply, push_patch(socket, to: group_page_path(socket.assigns.group, tab, 1))}
  end

  def handle_event("change_past_page", %{"page" => page_str}, socket) do
    {:noreply,
     push_patch(socket,
       to: group_page_path(socket.assigns.group, "past", parse_page(page_str))
     )}
  end

  def handle_event("join_group", _, socket) do
    user = socket.assigns.current_user

    case Communities.join_group(
           socket.assigns.group.id,
           %{source: socket.assigns.join_source},
           actor: user
         ) do
      {:ok, _} ->
        {:noreply,
         socket
         |> put_flash(:info, "You're in! Welcome to the group.")
         |> refresh_group()}

      {:error, _} ->
        {:noreply,
         put_flash(socket, :error, "We couldn't add you to the group. Please try again.")}
    end
  end

  def handle_event("watch_group", _, socket) do
    group = socket.assigns.group

    case Communities.watch_group(group.id, actor: socket.assigns.current_user) do
      {:ok, watch} ->
        {:noreply,
         socket
         |> assign(:watch, watch)
         |> put_flash(:info, "You're watching #{group.name}.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "We couldn't save that. Please try again.")}
    end
  end

  def handle_event("unwatch_group", _, %{assigns: %{watch: %{} = watch}} = socket) do
    case Communities.unwatch_group(watch, actor: socket.assigns.current_user) do
      :ok ->
        {:noreply,
         socket
         |> assign(:watch, nil)
         |> put_flash(:info, "You stopped watching #{socket.assigns.group.name}.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "We couldn't save that. Please try again.")}
    end
  end

  def handle_event("unwatch_group", _, socket), do: {:noreply, socket}

  def handle_event("show_all_members", _, socket),
    do: {:noreply, socket |> assign(:all_members?, true) |> refresh_group()}

  def handle_event("open_leave_dialog", _, %{assigns: %{can_leave_group: true}} = socket) do
    {:noreply, assign(socket, :leave_dialog_open, true)}
  end

  def handle_event("open_leave_dialog", _, socket), do: {:noreply, socket}

  def handle_event("cancel_leave_group", _, socket) do
    {:noreply, assign(socket, :leave_dialog_open, false)}
  end

  def handle_event("leave_group", _, %{assigns: %{leave_dialog_open: true}} = socket) do
    user = socket.assigns.current_user

    case leave_group(socket.assigns.group, user) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(:info, "You left the group.")
         |> refresh_group()}

      {:error, _} ->
        {:noreply,
         put_flash(socket, :error, "We couldn't take you out of the group. Please try again.")}
    end
  end

  def handle_event("leave_group", _, socket), do: {:noreply, socket}

  defp group_tab(%{archived_at: nil}, %{"tab" => tab}) when tab in ~w(past calendar), do: tab
  defp group_tab(%{archived_at: nil}, _params), do: "upcoming"
  defp group_tab(_group, _params), do: "past"

  defp get_group_by_slug(slug, actor) do
    Communities.get_visible_group_by_slug(slug,
      actor: actor,
      load: @group_loads,
      not_found_error?: true
    )
  end

  # Someone who can schedule for this group gets the organizer's version of
  # the empty grid, with the action that fills it. Everyone else reads the
  # plain fact.
  defp empty_huddlz_message("upcoming", true), do: "Members will see your next huddl here."
  defp empty_huddlz_message("upcoming", _can_create), do: "No upcoming huddlz scheduled."
  defp empty_huddlz_message(_past, _can_create), do: "No past huddlz found."

  defp group_meta(group) do
    %{
      title: "#{group.name} · huddlz",
      description: MetaHelpers.description(group, "Find and join this group on huddlz."),
      type: "website",
      url: url(~p"/groups/#{group.slug}"),
      image:
        MetaHelpers.image_url(group.current_image_url, GroupImages) ||
          generated_card_url(group)
    }
  end

  defp generated_card_url(%{is_public: true, slug: slug}),
    do: url(~p"/og/groups/#{slug}/card.png")

  defp generated_card_url(_group), do: nil

  defp current_user_membership(_group, nil), do: nil

  defp current_user_membership(group, user) do
    case Communities.get_membership_in_group(group.id, actor: user) do
      {:ok, membership} -> membership
      _ -> nil
    end
  end

  defp get_members(group, user) do
    group.id
    |> Communities.get_by_group!(actor: user, load: [user: [:current_profile_picture_url]])
    |> Enum.map(& &1.user)
  end

  defp leave_group(group, user) do
    case Communities.get_membership_in_group(group.id, actor: user) do
      {:ok, %{} = membership} ->
        Communities.leave_group(membership, actor: user)

      _ ->
        {:error, :not_a_member}
    end
  end

  defp get_watch(group, %{} = user, nil),
    do: Communities.get_group_watch!(group.id, actor: user, not_found_error?: false)

  defp get_watch(_group, _user, _membership), do: nil

  defp role_pill(%{group: group}), do: HuddlzWeb.GroupRole.label(group.viewer_role)

  defp assign_member_grid(socket, nil) do
    socket
    |> assign(:members_visible?, false)
    |> assign(:member_grid_extras, 0)
    |> stream(:member_grid, [], reset: true)
  end

  defp assign_member_grid(socket, members) do
    viewer = socket.assigns.current_user

    entries =
      members
      |> Enum.take(
        if socket.assigns.all_members?, do: length(members), else: @member_grid_visible
      )
      |> Enum.with_index()
      |> Enum.map(fn {member, index} ->
        %{
          id: member.id,
          member: member,
          mark_variant: member_mark_variant(index),
          reportable: ReportAccount.offer?(viewer, member.id, User.suspended?(member))
        }
      end)

    socket
    |> assign(:members_visible?, true)
    |> assign(:member_grid_extras, length(members) - length(entries))
    |> stream(:member_grid, entries, reset: true)
  end

  defp member_mark_variant(idx), do: "m#{Integer.mod(idx, 5) + 1}"

  attr :entry, :map, required: true

  defp grid_mark(assigns) do
    ~H"""
    <div
      class={["member-mark", @entry.mark_variant]}
      title={@entry.member.display_name || "Member"}
    >
      <%= if url = Avatar.picture_url(@entry.member) do %>
        <img src={url} alt={@entry.member.display_name || ""} />
      <% else %>
        {member_initials(@entry.member)}
      <% end %>
    </div>
    """
  end

  defp member_initials(member) do
    case Avatar.initials(member) do
      nil -> "?"
      initials -> initials
    end
  end

  defp description_paragraphs(description) do
    description
    |> to_string()
    |> String.split(~r/\R{2,}/, trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end
end
