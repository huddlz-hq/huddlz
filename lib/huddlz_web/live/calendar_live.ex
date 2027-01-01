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

  import HuddlzWeb.Components.ListingCards, only: [day_rail: 1]

  alias Huddlz.Communities
  alias HuddlzWeb.HuddlSchedule
  alias HuddlzWeb.HuddlStatus
  alias HuddlzWeb.Layouts
  alias HuddlzWeb.Live.Helpers.BrowserTimeZone
  alias HuddlzWeb.Live.Helpers.HuddlCardHelpers
  alias Phoenix.LiveView.JS
  require Logger

  @card_loads [:status, :group, :display_image_url]

  # What an entry says about the person's part in it, and in what order the
  # legend lists it.
  @statuses %{
    hosting_going: %{key: "hosting-going", label: "Hosting & going", variant: :violet, rank: 0},
    hosting: %{key: "hosting", label: "Hosting", variant: :violet, rank: 1},
    going: %{key: "going", label: "Going", variant: :sun, rank: 2},
    waitlisted: %{key: "waitlist", label: "Waitlist", variant: :warn, rank: 3},
    open: %{key: "open", label: "No RSVP", variant: :outline, rank: 9}
  }
  @past_statuses %{
    hosting_going: %{
      key: "past-hosting-attended",
      label: "Hosted & attended",
      variant: :muted,
      rank: 4
    },
    hosting: %{key: "past-hosting", label: "Hosted", variant: :muted, rank: 5},
    going: %{key: "past-attended", label: "Attended", variant: :muted, rank: 6},
    waitlisted: %{key: "past-waitlisted", label: "Waitlisted", variant: :muted, rank: 7}
  }

  # How many days with huddlz the agenda shows after today before pointing
  # at the month view for the rest.
  @agenda_days 7

  on_mount {HuddlzWeb.LiveUserAuth, :live_user_required}
  on_mount {HuddlzWeb.LiveUserAuth, :app}

  @impl true
  def mount(_params, _session, socket) do
    time_zone = BrowserTimeZone.for_socket(socket)
    today = DateTime.now!(time_zone) |> DateTime.to_date()

    {:ok,
     socket
     |> assign(:time_zone, time_zone)
     |> assign(:today, today)
     |> stream_configure(:legend_items, dom_id: &"calendar-legend-item-#{&1.key}")}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    today = socket.assigns.today
    view_mode = socket.assigns.live_action
    focus_week = parse_week(params["week"], today)

    focus_month =
      if view_mode == :week,
        do: Date.beginning_of_month(focus_week),
        else: parse_month(params["month"], today)

    focus_week = if view_mode == :week, do: focus_week, else: week_for_month(focus_month, today)
    open_day = parse_date(params["day"])
    grid = month_grid_window(focus_month)
    user = socket.assigns.current_user

    scope = parse_scope(params["scope"])
    own = load_entries(user, socket.assigns.time_zone)
    group_extras = load_group_extras(user, socket.assigns.time_zone, own, today)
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

    legend_items = legend_items(visible, today)

    {:noreply,
     socket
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
     |> assign(:open_day, open_day)
     |> assign(:day_entries, Enum.filter(all, &(&1.calendar_date == open_day)))
     # What each scope would show in the current view, so a chip's count
     # answers "how many here", not "how many ever".
     |> assign(:counts, %{
       mine: count_in_view(view_mode, own, window),
       groups: count_in_view(view_mode, everything, window)
     })
     |> assign(:grid, grid)
     |> assign(:entries, entries)
     |> assign(:entries_by_day, entries_by_day)
     |> assign(:first_run?, all == [])
     |> assign(:agenda_days, agenda_days)
     |> assign(:agenda_more, agenda_more)
     |> assign(:week_days, week_days)
     |> assign(:legend_empty?, legend_items == [])
     |> stream(:legend_items, legend_items, reset: true)}
  end

  defp parse_date(value) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      _ -> nil
    end
  end

  defp parse_date(_), do: nil

  # `YYYY-MM`. Anything unreadable means this month.
  defp parse_month(<<_::binary-size(7)>> = value, today),
    do: Date.beginning_of_month(parse_date(value <> "-01") || today)

  defp parse_month(_, today), do: Date.beginning_of_month(today)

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

  # Six weeks, starting on the Sunday on or before the first of the month.
  defp month_grid_window(month_first) do
    first = Date.beginning_of_week(month_first, :sunday)
    Date.range(first, Date.add(first, 41))
  end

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
    Map.merge(entry, %{calendar_starts_at: datetime, calendar_date: DateTime.to_date(datetime)})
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

  defp month_param(month, today) do
    if month != Date.beginning_of_month(today), do: Calendar.strftime(month, "%Y-%m")
  end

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

  defp format_month(month), do: Calendar.strftime(month, "%B %Y")

  defp format_count(count), do: ngettext("1 huddl", "%{count} huddlz", count)

  defp in_month?(day, month_first), do: Date.beginning_of_month(day) == month_first

  defp format_full_date(%Date{} = day), do: Calendar.strftime(day, "%A, %B %-d, %Y")

  defp day_accessible_label(day, focus_month, today) do
    [
      format_full_date(day),
      day == today && "today",
      !in_month?(day, focus_month) && "outside the selected month"
    ]
    |> Enum.filter(& &1)
    |> Enum.join(", ")
  end

  defp pill_class_for(entry, day, focus_month, today) do
    base = base_pill_class(entry, today)
    if in_month?(day, focus_month), do: base, else: base <> " out-of-month-pill"
  end

  defp base_pill_class(entry, today) do
    case entry_status(entry, today).variant do
      :muted -> "cal-pill past"
      :warn -> "cal-pill tentative waitlisted"
      :danger -> "cal-pill cancelled"
      :violet -> "cal-pill hosting"
      :sun -> "cal-pill going"
      :outline -> "cal-pill open"
    end
  end

  defp format_pill_tooltip(%{huddl: %{title: title}} = entry, today) do
    times = Enum.join([HuddlSchedule.start_time(entry.huddl) | your_time(entry)], " · ")
    "#{times} · #{title} · #{entry_status(entry, today).label}"
  end

  defp format_calendar_link_label(entry, today) do
    local = HuddlCardHelpers.local_starts_at(entry.huddl)
    date_and_time = Calendar.strftime(local, "%A, %B %-d, %Y at %-I:%M %p %Z")

    [entry.huddl.title, calendar_status_label(entry, today), date_and_time | your_date(entry)]
    |> Enum.join(", ")
  end

  defp your_time(entry), do: for(time <- List.wrap(local_start(entry)), do: "#{time} your time")

  # A huddl late in the day can fall on another date for the person looking.
  defp your_date(%{huddl: huddl, calendar_starts_at: mine} = entry) do
    same_date? = DateTime.to_date(mine) == DateTime.to_date(HuddlSchedule.local_starts_at(huddl))

    for time <- your_time(entry),
        do: if(same_date?, do: time, else: Calendar.strftime(mine, "%A, %B %-d at ") <> time)
  end

  # How a screen reader hears the status; the label on the page is shorter.
  defp calendar_status_label(entry, today) do
    waitlisted? = :waitlisted in entry.roles

    case entry_status(entry, today) do
      %{key: "past-hosting-attended"} ->
        "Hosted and attended, past"

      %{key: "past-hosting"} ->
        if waitlisted?, do: "Hosted and waitlisted, past", else: "Hosted, past"

      %{key: "past-waitlisted"} ->
        "Waitlisted, past"

      %{key: "past-attended"} ->
        "Attended, past"

      %{label: label} ->
        label
    end
  end

  attr :huddl, :map, required: true
  attr :rest, :global
  slot :inner_block, required: true

  defp calendar_entry(%{huddl: %{group: nil}} = assigns) do
    ~H"""
    <div role="group" {@rest}>{render_slot(@inner_block)}</div>
    """
  end

  defp calendar_entry(assigns) do
    ~H"""
    <.link navigate={~p"/groups/#{@huddl.group.slug}/huddlz/#{@huddl.id}"} {@rest}>
      {render_slot(@inner_block)}
    </.link>
    """
  end

  defp entry_status(%{huddl: %{status: status}} = entry, %Date{} = today) do
    past? = status != :in_progress and Date.before?(entry.calendar_date, today)
    statuses = if past?, do: @past_statuses, else: @statuses
    HuddlStatus.contextual_override(status) || Map.fetch!(statuses, relationship(entry.roles))
  end

  # Hosting comes first, and going is named beside it.
  defp relationship(roles) do
    cond do
      :hosting in roles and :attending in roles -> :hosting_going
      :hosting in roles -> :hosting
      :waitlisted in roles -> :waitlisted
      :attending in roles -> :going
      true -> :open
    end
  end

  defp legend_items(entries, today) do
    entries
    |> Enum.map(&entry_status(&1, today))
    |> Enum.uniq_by(& &1.key)
    |> Enum.sort_by(& &1.rank)
  end

  defp legend_swatch_class(%{variant: variant}), do: ["cal-legend-swatch", variant]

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
            entries_by_day={@entries_by_day}
            focus_month={@focus_month}
            grid={@grid}
            today={@today}
            nav={@nav}
            open_day={@open_day}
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
        nav={@nav}
      />

      <div
        :if={!@legend_empty?}
        id="calendar-legend"
        class="cal-legend"
        aria-label="Calendar statuses"
        phx-update="stream"
      >
        <span
          :for={{id, item} <- @streams.legend_items}
          id={id}
          class="cal-legend-item"
          data-status={item.key}
        >
          <span class={legend_swatch_class(item)} aria-hidden="true"></span>
          {item.label}
        </span>
      </div>
    </Layouts.app>
    """
  end

  defp scope_blurb(:mine),
    do: "The huddlz you're hosting, going to, or on the waitlist for."

  defp scope_blurb(:groups), do: "Your huddlz, plus everything coming up in your groups."

  # Previous / Today / Next for the month and week views. The labels are
  # visually hidden text rather than aria-labels so a test can click them
  # by name the way a person reads them.
  attr :previous, :string, required: true
  attr :today, :string, required: true
  attr :next, :string, required: true
  attr :unit, :string, required: true

  defp period_nav(assigns) do
    ~H"""
    <div class="cal-nav">
      <.link patch={@previous} class="cal-nav-btn">
        <.icon name="hero-chevron-left" class="size-4" />
        <span class="sr-only">Previous {@unit}</span>
      </.link>
      <.link patch={@today} class="cal-nav-today">
        Today
      </.link>
      <.link patch={@next} class="cal-nav-btn">
        <.icon name="hero-chevron-right" class="size-4" />
        <span class="sr-only">Next {@unit}</span>
      </.link>
    </div>
    """
  end

  attr :focus_month, Date, required: true
  attr :grid, Date.Range, required: true
  attr :entries, :list, required: true
  attr :entries_by_day, :map, required: true
  attr :today, Date, required: true
  attr :nav, :map, required: true
  attr :open_day, :any, required: true

  defp month_grid(assigns) do
    ~H"""
    <div>
      <div class="cal-calendar-panel">
        <table id="month-calendar" class="cal-calendar">
          <caption class="sr-only">
            Month calendar for {format_month(@focus_month)}
          </caption>
          <thead>
            <tr>
              <th :for={day <- Enum.take(@grid, 7)} scope="col" class="cal-day-name">
                <abbr title={Calendar.strftime(day, "%A")}>{Calendar.strftime(day, "%a")}</abbr>
              </th>
            </tr>
          </thead>
          <tbody>
            <tr :for={week <- Enum.chunk_every(@grid, 7)}>
              <td
                :for={day <- week}
                class={cell_class(day, @focus_month, @open_day)}
                aria-label={day_accessible_label(day, @focus_month, @today)}
                aria-current={if day == @today, do: "date"}
              >
                <div class="cal-cell-content">
                  <div class="cal-day-heading">
                    <.link
                      id={"calendar-day-link-#{Date.to_iso8601(day)}"}
                      patch={calendar_path(@nav, day: day)}
                      class={day_num_class(day, @today)}
                      aria-label={open_day_label(day, @entries_by_day)}
                    >
                      {day.day}
                    </.link>
                    <span
                      :if={day == @today}
                      class="cal-day-context"
                      aria-hidden="true"
                    >
                      Today
                    </span>
                    <span
                      :if={!in_month?(day, @focus_month)}
                      class="cal-day-context"
                      aria-hidden="true"
                    >
                      {Calendar.strftime(day, "%b")}
                    </span>
                  </div>
                  <.calendar_entry
                    :for={entry <- Map.get(@entries_by_day, day, [])}
                    id={"calendar-entry-#{entry.huddl.id}"}
                    huddl={entry.huddl}
                    class={pill_class_for(entry, day, @focus_month, @today)}
                    aria-label={format_calendar_link_label(entry, @today)}
                    aria-describedby={"calendar-entry-tooltip-#{entry.huddl.id}"}
                    data-status={entry_status(entry, @today).key}
                  >
                    <span class="cal-pill-primary" aria-hidden="true">
                      <time
                        class="cal-pill-time"
                        datetime={DateTime.to_iso8601(entry.huddl.starts_at)}
                      >
                        {HuddlSchedule.start_time(entry.huddl)}
                      </time>
                      <span :for={time <- your_time(entry)} class="cal-pill-yours">{time}</span>
                      <span class="cal-pill-separator">·</span>
                      <span class="cal-pill-title">{entry.huddl.title}</span>
                    </span>
                    <span class="cal-pill-status" aria-hidden="true">
                      {entry_status(entry, @today).label}
                    </span>
                    <span
                      id={"calendar-entry-tooltip-#{entry.huddl.id}"}
                      class="cal-pill-tooltip"
                      role="tooltip"
                    >
                      {format_pill_tooltip(entry, @today)}
                    </span>
                  </.calendar_entry>
                </div>
              </td>
            </tr>
          </tbody>
        </table>
      </div>

      <section
        :if={@entries != []}
        id="calendar-touch-agenda"
        class="cal-touch-agenda"
        aria-labelledby="calendar-touch-agenda-title"
      >
        <div class="cal-touch-agenda-heading">
          <p class="cal-touch-agenda-kicker">Calendar details</p>
          <h2 id="calendar-touch-agenda-title">huddlz shown above</h2>
        </div>
        <.agenda_list
          id="calendar-touch-agenda-list"
          entry_prefix="calendar-touch-entry"
          days={agenda_days(@entries, @focus_month, @today, anchor_today: false)}
          today={@today}
        />
      </section>
    </div>
    """
  end

  defp cell_class(day, focus_month, open_day) do
    [
      "cal-cell",
      !in_month?(day, focus_month) && "out-of-month",
      day == open_day && "is-open"
    ]
  end

  defp day_num_class(day, today) do
    if day == today, do: "cal-day-num is-today", else: "cal-day-num"
  end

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

  # One day's huddlz over the month grid: a side panel on wide screens and
  # a bottom sheet on phones. Everything about it is in the URL (`?day=`),
  # so closing it is a patch, Escape and the scrim do the same, and the
  # browser's back button reopens it after a visit to a huddl.
  attr :day, Date, required: true
  attr :entries, :list, required: true
  attr :today, Date, required: true
  attr :nav, :map, required: true

  defp day_panel(assigns) do
    assigns =
      assigns
      |> assign(:close, calendar_path(assigns.nav))
      |> assign(:return_focus, "#calendar-day-link-#{Date.to_iso8601(assigns.day)}")
      |> assign(:today?, assigns.day == assigns.today)

    ~H"""
    <div
      id="calendar-day-layer"
      class="cal-day-layer"
      phx-window-keydown={close_day(@close, @return_focus)}
      phx-key="escape"
      phx-mounted={JS.focus_first(to: "#calendar-day-panel")}
    >
      <div class="cal-day-scrim" phx-click={close_day(@close, @return_focus)} aria-hidden="true">
      </div>
      <.focus_wrap
        id="calendar-day-panel"
        class="cal-day-panel"
        role="dialog"
        aria-modal="true"
        aria-labelledby="calendar-day-panel-title"
        data-today={@today? || nil}
      >
        <div class="cal-day-head">
          <span class="cal-day-kicker">
            {Calendar.strftime(@day, "%A")}
            <span :if={@today?} class="cal-day-kicker-today">· Today</span>
          </span>
          <h2 id="calendar-day-panel-title" class="cal-agenda-day-title">
            {Calendar.strftime(@day, "%B %-d")}
          </h2>
          <span class="cal-day-count">{format_count(length(@entries))}</span>
          <.link
            id="calendar-day-close"
            patch={@close}
            phx-click={JS.focus(to: @return_focus)}
            class="modal-close"
          >
            <.icon name="hero-x-mark" class="size-5" />
            <span class="sr-only">Close</span>
          </.link>
        </div>
        <div class="cal-day-body">
          <.agenda_entry
            :for={entry <- @entries}
            id={"calendar-day-entry-#{entry.huddl.id}"}
            entry={entry}
            today={@today}
          />
          <p :if={@entries == []} class="cal-agenda-quiet">Nothing on this day.</p>
        </div>
        <div class="cal-day-foot">
          <.link
            id="calendar-day-week"
            patch={calendar_path(@nav, view: :week, week: Date.beginning_of_week(@day, :sunday))}
          >
            Open this week <.icon name="hero-arrow-right" class="size-4" />
          </.link>
        </div>
      </.focus_wrap>
    </div>
    """
  end

  defp close_day(path, return_focus) do
    JS.patch(path) |> JS.focus(to: return_focus)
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

  # The agenda list: one group per day with a date rail on the left and
  # the day's huddlz on the right, in time order. The next row is the next
  # thing, so an empty today says no more than that.
  attr :id, :string, required: true
  attr :entry_prefix, :string, required: true
  attr :days, :list, required: true
  attr :today, Date, required: true

  defp agenda_list(assigns) do
    ~H"""
    <div id={@id} class="cal-agenda">
      <div
        :for={day <- @days}
        id={"#{@id}-day-#{Date.to_iso8601(day.date)}"}
        class="cal-agenda-day"
        data-today={day.today? || nil}
        data-past={day.past? || nil}
        data-blank={day.blank? || nil}
      >
        <.day_rail day={day} month="%b" />
        <div class="cal-agenda-entries">
          <.agenda_entry
            :for={entry <- day.entries}
            id={"#{@entry_prefix}-#{entry.huddl.id}"}
            entry={entry}
            today={@today}
          />
          <p :if={day.entries == [] && !day.blank?} class="cal-agenda-quiet">Nothing today.</p>
        </div>
      </div>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :entry, :map, required: true
  attr :today, Date, required: true

  defp agenda_entry(assigns) do
    assigns = assign(assigns, :status, entry_status(assigns.entry, assigns.today))

    ~H"""
    <.calendar_entry
      id={@id}
      huddl={@entry.huddl}
      class="cal-agenda-entry"
      data-status={@status.key}
      data-ended={@entry.huddl.status == :completed}
    >
      <div class="cal-agenda-thumb">
        <%= if @entry.huddl.group && @entry.huddl.display_image_url do %>
          <.cover_image
            id={"#{@id}-cover"}
            class="cal-agenda-thumb-img"
            image_url={@entry.huddl.display_image_url}
          />
        <% else %>
          <.cover_fallback name={
            if @entry.huddl.group, do: @entry.huddl.group.name, else: @entry.huddl.title
          } />
        <% end %>
      </div>
      <div class="cal-agenda-body">
        <time class="cal-agenda-time" datetime={DateTime.to_iso8601(@entry.huddl.starts_at)}>
          {HuddlSchedule.start_time(@entry.huddl)}
          <span :if={local = local_start(@entry)} class="cal-agenda-local">{local} your time</span>
        </time>
        <span class="cal-agenda-title">{@entry.huddl.title}</span>
        <span :if={@entry.huddl.group} class="cal-agenda-meta">
          <span>{@entry.huddl.group.name}</span>
          <span class="dot" aria-hidden="true"></span>
          <span>{HuddlCardHelpers.place_label(@entry.huddl)}</span>
        </span>
      </div>
      <div class="cal-agenda-side">
        <.card_tag :if={@entry.huddl.status == :in_progress} variant={:live}>Happening now</.card_tag>
        <.pill
          :if={@status.variant != :outline}
          variant={@status.variant}
          class="cal-entry-status"
          data-status={@status.key}
        >
          {@status.label}
        </.pill>
        <span
          :if={countdown?(@status) and @entry.huddl.status != :in_progress}
          class="cal-agenda-relative"
        >
          {HuddlCardHelpers.relative_time(@entry.huddl,
            time_zone: @entry.calendar_starts_at.time_zone
          )}
        </span>
      </div>
    </.calendar_entry>
    """
  end

  # On a phone the day is the only link in its cell, so it says what's inside.
  defp open_day_label(day, entries_by_day) do
    case length(Map.get(entries_by_day, day, [])) do
      0 -> "Open " <> format_full_date(day)
      1 -> "Open #{format_full_date(day)}, 1 huddl"
      count -> "Open #{format_full_date(day)}, #{count} huddlz"
    end
  end

  # When a huddl starts on the clock of the person looking, if theirs differs.
  defp local_start(%{huddl: huddl, calendar_starts_at: mine}) do
    theirs = HuddlSchedule.local_starts_at(huddl)

    if NaiveDateTime.compare(DateTime.to_naive(mine), DateTime.to_naive(theirs)) != :eq,
      do: Calendar.strftime(mine, "%-I:%M %p")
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

  # Groups entries by calendar day, in date order. With `anchor_today: true`
  # the list always gets a row for today, with or without a huddl on it, so
  # it reads as today, then what is next. Days outside `reference_month`
  # name their month on the rail.
  defp agenda_days(entries, reference_month, today, anchor_today: anchor?) do
    grouped = Enum.group_by(entries, & &1.calendar_date)
    grouped = if anchor?, do: Map.put_new(grouped, today, []), else: grouped

    grouped
    |> Enum.sort_by(fn {date, _entries} -> date end, Date)
    |> Enum.map(fn {date, entries} ->
      agenda_day(date, entries, today, other_month?: !in_month?(date, reference_month))
    end)
  end

  defp agenda_day(date, entries, today, marks) do
    Enum.into(marks, %{
      date: date,
      entries: entries,
      today?: date == today,
      past?: Date.before?(date, today),
      blank?: false
    })
  end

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

  # A countdown only makes sense for something still going ahead: not for
  # the past, and not for a cancelled huddl.
  defp countdown?(%{variant: :muted}), do: false
  defp countdown?(%{key: "cancelled"}), do: false
  defp countdown?(_status), do: true
end
