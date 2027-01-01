defmodule HuddlzWeb.Components.HuddlCalendar do
  @moduledoc """
  What a calendar of huddlz is made of: the month grid, the panel for one of
  its days, the day-by-day list and the legend. The personal calendar
  (`HuddlzWeb.CalendarLive`) and a group's (`HuddlzWeb.GroupLive.Show`) each
  decide which huddlz go on it and where its links lead.

  They draw entries, maps with:

    * `:huddl` - with `:status`, `:group` and `:display_image_url` loaded
    * `:roles` - a `MapSet` of what the viewer is to the huddl: `:hosting`,
      `:attending`, `:waitlisted`, or `:member` of its group without an RSVP.
      Empty, the entry says how far along the huddl is instead
    * `:calendar_date` - the day it is drawn on
    * `:calendar_starts_at` - its start on the viewer's clock
    * `:countdown` - how far away it is, from `put_countdown/1`
  """
  use HuddlzWeb, :html

  import HuddlzWeb.Components.ListingCards, only: [day_rail: 1]

  alias HuddlzWeb.HuddlSchedule
  alias HuddlzWeb.HuddlStatus
  alias HuddlzWeb.Live.Helpers.HuddlCardHelpers
  alias HuddlzWeb.Moments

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

  @doc """
  Previous / Today / Next for a month or a week. The labels are visually hidden
  text rather than aria-labels so a test can click them by name the way a person
  reads them.
  """
  attr :previous, :string, required: true
  attr :today, :string, required: true
  attr :next, :string, required: true
  attr :unit, :string, required: true

  def period_nav(assigns) do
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

  @doc """
  A month of huddlz: a grid of days, and on touch screens or where the grid is
  narrow, the same huddlz as a list below it.
  """
  attr :focus_month, Date, required: true
  attr :entries, :list, required: true, doc: "the entries on the days of `month_grid_window/1`"
  attr :today, Date, required: true
  attr :open_day, :any, required: true
  attr :day_path, :any, required: true, doc: "function from a day to the address that opens it"

  def month_grid(assigns) do
    assigns =
      assign(assigns,
        grid: month_grid_window(assigns.focus_month),
        entries_by_day: Enum.group_by(assigns.entries, & &1.calendar_date)
      )

    ~H"""
    <div class="cal-month">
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
                      patch={@day_path.(day)}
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
                      :if={day != @today and !in_month?(day, @focus_month)}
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

  @doc """
  One day's huddlz over the month grid: a side panel on wide screens and a
  bottom sheet on phones. Everything about it is in the URL (`?day=`), so
  closing it is a patch to `close`, Escape and the scrim do the same, and the
  browser's back button reopens it after a visit to a huddl.
  """
  attr :day, Date, required: true
  attr :entries, :list, required: true
  attr :today, Date, required: true
  attr :close, :string, required: true
  slot :foot

  def day_panel(assigns) do
    assigns =
      assigns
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
        <div :if={@foot != []} class="cal-day-foot">{render_slot(@foot)}</div>
      </.focus_wrap>
    </div>
    """
  end

  defp close_day(path, return_focus) do
    JS.patch(path) |> JS.focus(to: return_focus)
  end

  @doc """
  The agenda list: one group per day with a date rail on the left and the day's
  huddlz on the right, in time order. The next row is the next thing, so an
  empty today says no more than that.
  """
  attr :id, :string, required: true
  attr :entry_prefix, :string, required: true
  attr :days, :list, required: true
  attr :today, Date, required: true

  def agenda_list(assigns) do
    ~H"""
    <div id={@id} class="cal-agenda" data-live-list>
      <div
        :for={day <- @days}
        id={"#{@id}-day-#{Date.to_iso8601(day.date)}"}
        class="cal-agenda-day"
        data-today={day.today? || nil}
        data-past={day.past? || nil}
        data-blank={day.blank? || nil}
      >
        <.day_rail day={day} month="%b" />
        <div class="cal-agenda-entries" data-live-list>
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
          :if={@status.variant not in [:outline, :plain]}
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
          {@entry.countdown}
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
  # It names the weekday if that isn't the day the huddl is drawn on.
  defp local_start(%{calendar_starts_at: mine, calendar_date: day} = entry) do
    format = if DateTime.to_date(mine) == day, do: "%-I:%M %p", else: "%a %-I:%M %p"
    if other_clock?(entry), do: Calendar.strftime(mine, format)
  end

  @doc """
  The entry with how far away it is. That is part of the entry because LiveView
  leaves a label alone while the huddl it is about stays the same.
  """
  def put_countdown(%{huddl: huddl} = entry) do
    countdown = HuddlCardHelpers.relative_time(huddl, time_zone: drawn_zone(entry))
    Map.put(entry, :countdown, countdown)
  end

  @doc """
  When the entries next change by themselves: each counts the hours to its
  start, then says "Happening now" until its end.
  """
  def countdowns(entries) do
    now = DateTime.utc_now()

    entries
    |> Enum.map(& &1.huddl)
    |> Moments.starts_and_ends()
    |> Enum.filter(&DateTime.after?(&1, now))
    |> Enum.map(&Moments.next_whole_hour/1)
  end

  # Whose clock says it starts on the day it is drawn on: the viewer's, if it can.
  defp drawn_zone(%{huddl: huddl, calendar_starts_at: mine, calendar_date: day}),
    do: if(DateTime.to_date(mine) == day, do: mine.time_zone, else: huddl.time_zone)

  defp other_clock?(%{huddl: huddl, calendar_starts_at: mine}) do
    theirs = HuddlSchedule.local_starts_at(huddl)
    NaiveDateTime.compare(DateTime.to_naive(mine), DateTime.to_naive(theirs)) != :eq
  end

  @doc "What the colors on show stand for."
  attr :items, :list, required: true, doc: "from `legend_items/2`"

  def calendar_legend(assigns) do
    ~H"""
    <div
      :if={@items != []}
      id="calendar-legend"
      class="cal-legend"
      aria-label="Calendar statuses"
    >
      <span
        :for={item <- @items}
        id={"calendar-legend-item-#{item.key}"}
        class="cal-legend-item"
        data-status={item.key}
      >
        <span class={["cal-legend-swatch", item.variant]} aria-hidden="true"></span>
        {item.label}
      </span>
    </div>
    """
  end

  @doc """
  The days of an agenda list: entries by calendar day, in date order. With
  `anchor_today: true` the list always gets a row for today, with or without a
  huddl on it, so it reads as today, then what is next. Days outside
  `reference_month` name their month on the rail.
  """
  def agenda_days(entries, reference_month, today, anchor_today: anchor?) do
    grouped = Enum.group_by(entries, & &1.calendar_date)
    grouped = if anchor?, do: Map.put_new(grouped, today, []), else: grouped

    grouped
    |> Enum.sort_by(fn {date, _entries} -> date end, Date)
    |> Enum.map(fn {date, entries} ->
      agenda_day(date, entries, today, other_month?: !in_month?(date, reference_month))
    end)
  end

  @doc "One day of an agenda list."
  def agenda_day(date, entries, today, marks) do
    Enum.into(marks, %{
      date: date,
      entries: entries,
      today?: date == today,
      past?: Date.before?(date, today),
      blank?: false
    })
  end

  @doc "The date in an address (`YYYY-MM-DD`), or nil if it can't be read."
  def parse_date(value) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      _ -> nil
    end
  end

  def parse_date(_), do: nil

  @doc "The first day of the month in an address (`YYYY-MM`). Anything unreadable means this month."
  def parse_month(<<_::binary-size(7)>> = value, today),
    do: Date.beginning_of_month(parse_date(value <> "-01") || today)

  def parse_month(_, today), do: Date.beginning_of_month(today)

  @doc "The days a month's grid shows: six weeks, from the Sunday on or before the first."
  def month_grid_window(month_first) do
    first = Date.beginning_of_week(month_first, :sunday)
    Date.range(first, Date.add(first, 41))
  end

  @doc "A month as it goes in an address, or nil for this month."
  def month_param(month, today) do
    if month != Date.beginning_of_month(today), do: Calendar.strftime(month, "%Y-%m")
  end

  @doc "January 2027"
  def format_month(month), do: Calendar.strftime(month, "%B %Y")

  @doc "3 huddlz"
  def format_count(count), do: ngettext("1 huddl", "%{count} huddlz", count)

  @doc "Whether the day is in the month that starts on `month_first`."
  def in_month?(day, month_first), do: Date.beginning_of_month(day) == month_first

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
      :plain -> "cal-pill plain"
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
    date = if same_date?, do: "", else: "%A, %B %-d at "

    if other_clock?(entry),
      do: [Calendar.strftime(mine, date <> "%-I:%M %p your time")],
      else: []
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
    began = DateTime.to_date(entry.calendar_starts_at)
    past? = status == :completed and Date.before?(began, today)
    statuses = if past?, do: @past_statuses, else: @statuses

    HuddlStatus.contextual_override(status) ||
      Map.get_lazy(statuses, relationship(entry.roles), fn -> own_status(status) end)
  end

  # What a huddl the viewer has no part in says: how far along it is.
  defp own_status(status) do
    variant = if status == :completed, do: :muted, else: :plain
    %{key: to_string(status), label: HuddlStatus.label(status), variant: variant}
  end

  # Hosting comes first, and going is named beside it.
  defp relationship(roles) do
    cond do
      :hosting in roles and :attending in roles -> :hosting_going
      :hosting in roles -> :hosting
      :waitlisted in roles -> :waitlisted
      :attending in roles -> :going
      :member in roles -> :open
      true -> :none
    end
  end

  @doc "What the viewer is to the huddlz on show, in the order the legend lists it."
  def legend_items(entries, today) do
    entries
    |> Enum.reject(&Enum.empty?(&1.roles))
    |> Enum.map(&entry_status(&1, today))
    |> Enum.uniq_by(& &1.key)
    |> Enum.sort_by(& &1.rank)
  end

  # A countdown only makes sense for something still going ahead: not for
  # the past, and not for a cancelled huddl.
  defp countdown?(%{variant: :muted}), do: false
  defp countdown?(%{key: "cancelled"}), do: false
  defp countdown?(_status), do: true
end
