defmodule HuddlzWeb.CalendarLive do
  @moduledoc """
  LiveView at `/agenda`, `/calendar/week` and `/calendar/month`. Personal
  schedule of huddlz the signed-in user is hosting, attending, or watching
  from the waitlist. Three views over the same entries, each with its own
  address:

    * the agenda, `/agenda`, is the signed-in home page. It ignores the
      month: it starts at today and runs forward through the next few days
      that have huddlz, retaining running huddlz from earlier days;
    * the week, `/calendar/week?week=YYYY-MM-DD`, is the same day-by-day
      list for one Sunday-to-Saturday week, every day drawn, any week;
    * the month grid, `/calendar/month?month=YYYY-MM`, is the overview. A
      day in it opens as a panel, `?day=YYYY-MM-DD`, listing that day's
      huddlz.

  Every piece of state is in the URL, so closing the panel, the browser's
  back button and returning from a huddl all land on the same view.
  `?scope=groups` widens every view from the person's own RSVPs to
  everything their groups have scheduled.
  """
  use HuddlzWeb, :live_view

  import HuddlzWeb.Components.HuddlCalendar
  import HuddlzWeb.GroupUpdates
  import HuddlzWeb.Moments

  alias Huddlz.Communities
  alias HuddlzWeb.Layouts
  alias HuddlzWeb.Live.Helpers.BrowserTimeZone
  alias HuddlzWeb.LiveUserAuth
  require Logger

  @card_loads [:status, :group, :display_image_url]

  # What the calendar follows in the person's groups, and in others they RSVPd in.
  @news [:details, :huddlz]

  # How many days with huddlz the agenda shows after today before pointing
  # at the month view for the rest.
  @agenda_days 7

  on_mount {HuddlzWeb.LiveUserAuth, :live_user_required}
  on_mount {HuddlzWeb.LiveUserAuth, :app}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:time_zone, BrowserTimeZone.for_socket(socket))
     |> follow(rsvps: socket.assigns.current_user.id)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    today = today(socket.assigns.time_zone)
    view_mode = socket.assigns.live_action
    focus_week = parse_week(params["week"], today)

    focus_month =
      if view_mode == :week,
        do: Date.beginning_of_month(focus_week),
        else: parse_month(params["month"], today)

    focus_week = if view_mode == :week, do: focus_week, else: week_for_month(focus_month, today)
    scope = parse_scope(params["scope"])

    {:noreply,
     socket
     |> assign(:params, params)
     |> assign(:today, today)
     |> assign(:page_title, page_title(view_mode))
     |> assign(:focus_month, focus_month)
     |> assign(:focus_week, focus_week)
     |> assign(:view_mode, view_mode)
     |> assign(:scope, scope)
     |> assign(:nav, %{
       view: view_mode,
       month: focus_month,
       week: focus_week,
       scope: scope,
       today: today
     })
     |> assign(:open_day, parse_date(params["day"]))
     |> assign(:grid, month_grid_window(focus_month))
     |> load_huddlz()}
  end

  # A huddl or a group on the calendar changed, or the person has a new one.
  @impl true
  def handle_info({:group_changed, _id}, socket),
    do: {:noreply, socket |> LiveUserAuth.refresh_sidebar_groups() |> load_huddlz()}

  def handle_info({news, _id}, socket)
      when news in [:huddl_changed, :organizer_access_changed] do
    skip_waiting_huddl_changes()
    {:noreply, load_huddlz(socket)}
  end

  # A huddl started or ended, or it is tomorrow and the same address means
  # another day.
  def handle_info(:moment_passed, socket), do: handle_params(socket.assigns.params, nil, socket)

  defp load_huddlz(socket) do
    %{
      current_user: user,
      time_zone: time_zone,
      today: today,
      view_mode: view_mode,
      scope: scope,
      focus_month: focus_month,
      focus_week: focus_week,
      grid: grid,
      open_day: open_day
    } = socket.assigns

    socket = follow_own_groups(socket, @news)
    own = load_entries(user, time_zone)
    group_extras = load_group_extras(user, time_zone, own, today)
    everything = merge_entries(own, group_extras)
    all = if scope == :groups, do: everything, else: own
    entries = Enum.filter(all, &(&1.calendar_date in grid))
    entries_by_day = Enum.group_by(entries, & &1.calendar_date)
    {agenda_days, agenda_more} = agenda_window(all, today)
    week_days = week_days(entries_by_day, focus_week, today)
    window = %{today: today, week: focus_week, month: focus_month}

    visible =
      case view_mode do
        :month -> entries
        :week -> Enum.flat_map(week_days, & &1.entries)
        :agenda -> Enum.flat_map(agenda_days, & &1.entries)
      end

    socket
    |> follow_groups(Enum.map(own, & &1.huddl.group_id), @news)
    |> wake_at([end_of_day(time_zone) | countdowns(everything)])
    |> assign(:day_entries, Enum.filter(all, &(&1.calendar_date == open_day)))
    # What each scope would show in the current view, so a chip's count
    # answers "how many here", not "how many ever".
    |> assign(:counts, %{
      mine: count_in_view(view_mode, own, window),
      groups: count_in_view(view_mode, everything, window)
    })
    |> assign(:entries, entries)
    |> assign(:first_run?, all == [])
    |> assign(:agenda_days, agenda_days)
    |> assign(:agenda_more, agenda_more)
    |> assign(:week_days, week_days)
    |> assign(:legend_items, legend_items(visible, today))
  end

  # Any date in the week names it; the week runs Sunday to Saturday, like
  # the month grid. Anything unreadable means this week.
  defp parse_week(value, today), do: Date.beginning_of_week(parse_date(value) || today, :sunday)

  defp page_title(:agenda), do: "Agenda"
  defp page_title(_view), do: "Calendar"

  # "America/New_York" as people say it: "New York".
  defp place_of(time_zone),
    do: time_zone |> String.split("/") |> List.last() |> String.replace("_", " ")

  defp nav_key(:agenda), do: "agenda"
  defp nav_key(_view), do: "calendar"

  # The week the Week tab opens from a month: this week when today is in
  # that month, otherwise the month's first week.
  defp week_for_month(month_first, today) do
    day = if in_month?(today, month_first), do: today, else: month_first
    Date.beginning_of_week(day, :sunday)
  end

  defp parse_scope("groups"), do: :groups
  defp parse_scope(_), do: :mine

  # Every huddl the person hosts, attends or waits on, in calendar time,
  # soonest first. The search already fetches them all, so the month grid,
  # the agenda and the first-run check all read from this one list.
  defp load_entries(user, time_zone) do
    [:hosting, :attending, :waitlisted]
    |> Enum.flat_map(fn role -> fetch(user, role) end)
    |> merge_entry_roles()
    |> Enum.filter(& &1.huddl.starts_at)
    |> Enum.map(&put_calendar_time(&1, time_zone))
    |> Enum.sort_by(& &1.huddl.starts_at, DateTime)
  end

  # Upcoming huddlz from groups the person owns or has joined that they have
  # not responded to. Their own entries win on overlap, and the past is left
  # out: a huddl they did not attend is not a calendar fact.
  defp load_group_extras(user, time_zone, own, today) do
    own_ids = MapSet.new(own, & &1.huddl.id)

    user
    |> fetch(:member)
    |> Enum.reject(&MapSet.member?(own_ids, &1.huddl.id))
    |> Enum.filter(& &1.huddl.starts_at)
    |> Enum.map(&%{huddl: &1.huddl, roles: MapSet.new([:member])})
    |> Enum.map(&put_calendar_time(&1, time_zone))
    |> Enum.filter(&current_or_future?(&1, today))
  end

  defp merge_entries(own, extras) do
    Enum.sort_by(own ++ extras, & &1.huddl.starts_at, DateTime)
  end

  defp count_in_view(:agenda, entries, %{today: today}) do
    {days, _more} = agenda_window(entries, today)
    days |> Enum.map(&length(&1.entries)) |> Enum.sum()
  end

  defp count_in_view(:week, entries, %{week: week}),
    do: Enum.count(entries, &(Date.diff(&1.calendar_date, week) in 0..6))

  defp count_in_view(:month, entries, %{month: month}),
    do: Enum.count(entries, &in_month?(&1.calendar_date, month))

  defp fetch(user, role) do
    case Communities.search_huddlz(
           nil,
           :all,
           nil,
           nil,
           nil,
           nil,
           role,
           actor: user,
           page: false,
           load: @card_loads
         ) do
      {:ok, huddls} when is_list(huddls) ->
        Enum.map(huddls, &%{huddl: &1, role: role})

      {:error, reason} ->
        Logger.warning("CalendarLive search failed (#{role}): #{inspect(reason)}")
        []
    end
  end

  defp merge_entry_roles(entries) do
    entries
    |> Enum.group_by(& &1.huddl.id)
    |> Enum.map(fn {_id, [%{huddl: huddl} | _] = matches} ->
      %{huddl: huddl, roles: MapSet.new(matches, & &1.role)}
    end)
  end

  defp put_calendar_time(entry, time_zone) do
    datetime = DateTime.shift_zone!(entry.huddl.starts_at, time_zone)

    entry
    |> Map.merge(%{calendar_starts_at: datetime, calendar_date: DateTime.to_date(datetime)})
    |> put_countdown()
  end

  # The page's own URL, from the current state (`@nav`) with anything in
  # `overrides` changed. Each view has its own path; the month only
  # matters to the month view and the week to the week view; the defaults
  # (this week, this month, own RSVPs, no day open) are left out, and an
  # open day never outlives a view change.
  defp calendar_path(nav, overrides \\ []) do
    nav = Enum.into(overrides, Map.put(nav, :day, nil))

    params =
      [
        month: nav.view == :month && month_param(nav.month, nav.today),
        week: nav.view == :week && week_param(nav.week, nav.today),
        scope: nav.scope == :groups && "groups",
        day: nav.day && Date.to_iso8601(nav.day)
      ]
      |> Enum.filter(fn {_key, value} -> value end)

    page_path(nav.view, params)
  end

  defp page_path(:agenda, params), do: ~p"/agenda?#{params}"
  defp page_path(:week, params), do: ~p"/calendar/week?#{params}"
  defp page_path(:month, params), do: ~p"/calendar/month?#{params}"

  defp week_param(week, today) do
    if week != Date.beginning_of_week(today, :sunday), do: Date.to_iso8601(week)
  end

  # "Sep 6 – 12, 2026", naming the second month or year only when it
  # changes across the week.
  defp format_week(start) do
    finish = Date.add(start, 6)
    start_format = if start.year == finish.year, do: "%b %-d", else: "%b %-d, %Y"
    finish_format = if start.month == finish.month, do: "%-d, %Y", else: "%b %-d, %Y"

    Calendar.strftime(start, start_format) <> " – " <> Calendar.strftime(finish, finish_format)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      unread_notification_count={@unread_notification_count}
      sidebar_owned_groups={@sidebar_owned_groups}
      active={nav_key(@view_mode)}
    >
      <.page_head title={page_title(@view_mode)}>
        {scope_blurb(@scope)} Days follow
        <strong id="calendar-time-zone">{place_of(@time_zone)}</strong>
        time, and each huddl shows the time where it happens.
      </.page_head>

      <div class="cal-toolbar">
        <%= case @view_mode do %>
          <% :month -> %>
            <.period_nav
              previous={calendar_path(@nav, month: Date.shift(@focus_month, month: -1))}
              today={calendar_path(@nav, month: Date.beginning_of_month(@today))}
              next={calendar_path(@nav, month: Date.shift(@focus_month, month: 1))}
              unit="month"
            />
            <div class="cal-month-title">
              <span class="cal-month-name">{format_month(@focus_month)}</span>
              <span class="cal-month-count">{format_count(@counts[@scope])}</span>
            </div>
          <% :week -> %>
            <.period_nav
              previous={calendar_path(@nav, week: Date.add(@focus_week, -7))}
              today={calendar_path(@nav, week: Date.beginning_of_week(@today, :sunday))}
              next={calendar_path(@nav, week: Date.add(@focus_week, 7))}
              unit="week"
            />
            <div class="cal-month-title">
              <span class="cal-month-name">{format_week(@focus_week)}</span>
              <span class="cal-month-count">{format_count(@counts[@scope])}</span>
            </div>
          <% :agenda -> %>
            <div class="cal-month-title">
              <span class="cal-month-name">What's next</span>
              <span class="cal-month-count">{format_count(@counts[@scope])}</span>
            </div>
        <% end %>

        <div :if={@view_mode != :agenda} class="cal-view-tabs">
          <.link
            :for={{view, label} <- [week: "Week", month: "Month"]}
            id={"calendar-view-#{view}"}
            patch={calendar_path(@nav, view: view)}
            class={["scope-tab", @view_mode == view && "is-active"]}
            aria-current={if @view_mode == view, do: "page"}
          >
            {label}
          </.link>
        </div>
      </div>

      <div class="chip-group cal-scope" aria-label="Whose huddlz to show">
        <.chip
          id="calendar-scope-mine"
          patch={calendar_path(@nav, scope: :mine)}
          active={@scope == :mine}
          count={@counts.mine}
        >
          RSVPs
        </.chip>
        <.chip
          id="calendar-scope-groups"
          patch={calendar_path(@nav, scope: :groups)}
          active={@scope == :groups}
          count={@counts.groups}
        >
          Groups
        </.chip>
      </div>

      <%= case @view_mode do %>
        <% :month -> %>
          <.month_grid
            entries={@entries}
            focus_month={@focus_month}
            today={@today}
            open_day={@open_day}
            day_path={&calendar_path(@nav, day: &1)}
          />
          <.first_run_empty :if={@first_run?} />
        <% :week -> %>
          <.week_view days={@week_days} today={@today} first_run?={@first_run?} />
        <% :agenda -> %>
          <.agenda_view
            days={@agenda_days}
            more={@agenda_more}
            today={@today}
            nav={@nav}
            first_run?={@first_run?}
          />
      <% end %>

      <.day_panel
        :if={@open_day}
        day={@open_day}
        entries={@day_entries}
        today={@today}
        close={calendar_path(@nav)}
      >
        <:foot>
          <.link
            id="calendar-day-week"
            patch={calendar_path(@nav, view: :week, week: Date.beginning_of_week(@open_day, :sunday))}
          >
            Open this week <.icon name="hero-arrow-right" class="size-4" />
          </.link>
        </:foot>
      </.day_panel>

      <.calendar_legend items={@legend_items} />
    </Layouts.app>
    """
  end

  defp scope_blurb(:mine),
    do: "The huddlz you're hosting, going to, or on the waitlist for."

  defp scope_blurb(:groups), do: "Your huddlz, plus everything coming up in your groups."

  # The first run: no huddl in any month. Says what the page holds and
  # offers the action that fills it. The agenda is the signed-in home, so
  # its copy speaks of the agenda rather than the calendar.
  attr :agenda?, :boolean, default: false

  defp first_run_empty(assigns) do
    ~H"""
    <.empty_state
      id="calendar-first-run"
      icon="hero-calendar"
      title={if @agenda?, do: "Nothing on your agenda yet", else: "Your calendar is empty"}
      data-first-run
    >
      <%= if @agenda? do %>
        huddlz you RSVP to show up here, soonest first.
      <% else %>
        huddlz you RSVP to show up here, in their own time zone.
      <% end %>
      <:action>
        <.button variant={:primary} navigate={~p"/discover"}>
          <.icon name="hero-magnifying-glass" class="size-4" /> Find a huddl
        </.button>
      </:action>
    </.empty_state>
    """
  end

  # One calendar week as the agenda list: every day drawn, empty days as a
  # bare rail row, so the shape of the week reads at a glance.
  attr :days, :list, required: true
  attr :today, Date, required: true
  attr :first_run?, :boolean, default: false

  defp week_view(assigns) do
    ~H"""
    <.agenda_list id="calendar-week" entry_prefix="calendar-entry" days={@days} today={@today} />
    <.first_run_empty :if={@first_run?} />
    """
  end

  attr :days, :list, required: true
  attr :more, :any, required: true, doc: "first day with huddlz beyond the window, or nil"
  attr :today, Date, required: true
  attr :nav, :map, required: true
  attr :first_run?, :boolean, default: false

  defp agenda_view(assigns) do
    ~H"""
    <%= if @first_run? do %>
      <.first_run_empty agenda?={true} />
    <% else %>
      <%= if Enum.all?(@days, &(&1.entries == [])) do %>
        <.empty_state id="calendar-agenda-empty" icon="hero-calendar" title="Nothing coming up">
          Your next RSVP will land here.
          <:action>
            <.button variant={:secondary} navigate={~p"/discover"}>Browse huddlz</.button>
          </:action>
        </.empty_state>
      <% else %>
        <.agenda_list
          id="calendar-agenda"
          entry_prefix="calendar-entry"
          days={@days}
          today={@today}
        />
        <p :if={@more} id="calendar-agenda-more" class="cal-agenda-more">
          More after {Calendar.strftime(List.last(@days).date, "%A, %B %-d")}.
          <.link patch={calendar_path(@nav, view: :month, month: Date.beginning_of_month(@more))}>
            Open {format_month(@more)} in the month view
          </.link>
        </p>
      <% end %>
    <% end %>
    """
  end

  # The agenda window: today, then the next @agenda_days days that have
  # huddlz, whatever month they fall in. Returns the day groups and the
  # first day with huddlz beyond the window, if any.
  defp agenda_window(entries, today) do
    upcoming = Enum.filter(entries, &current_or_future?(&1, today))
    dates = upcoming |> Enum.map(& &1.calendar_date) |> Enum.uniq()
    {shown, rest} = Enum.split(dates, @agenda_days)
    shown = MapSet.new(shown)
    windowed = Enum.filter(upcoming, &MapSet.member?(shown, &1.calendar_date))

    {agenda_days(windowed, Date.beginning_of_month(today), today, anchor_today: true),
     List.first(rest)}
  end

  defp current_or_future?(%{huddl: %{status: :in_progress}}, _today), do: true

  defp current_or_future?(entry, today),
    do: not Date.before?(entry.calendar_date, today)

  # The seven days of the week starting on `week_start`, every one drawn.
  # An empty day that is not today is blank: a rail with nothing beside
  # it. The rail names the month only where it changes mid-week; the
  # toolbar already names the week. The month's grid always holds the week.
  defp week_days(entries_by_day, week_start, today) do
    for date <- Date.range(week_start, Date.add(week_start, 6)) do
      entries = Map.get(entries_by_day, date, [])

      agenda_day(date, entries, today,
        other_month?: date != week_start && date.day == 1,
        blank?: entries == [] && date != today
      )
    end
  end
end
