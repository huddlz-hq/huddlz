defmodule HuddlzWeb.AdminLive.NextDays do
  @moduledoc """
  The "Next 30 days" card of the admin overview: how much is planned, a month
  with one dot per huddl, and the huddlz themselves, either the soonest few or
  those of the day picked in the month.

  The days are the administrator's own, so each huddl sits on the date it
  starts for them, which can differ from the date where it meets.
  """
  use HuddlzWeb, :html

  import HuddlzWeb.Components.Homes

  @days 30
  @shown 6
  # Fewer empty days than this before today, and the dates get a row of their own.
  @room_for_dates 4

  attr :huddlz, :list, required: true, doc: "soonest first, each with its group and RSVPs so far"
  attr :time_zone, :string, required: true, doc: "the administrator's"
  attr :today, Date, required: true
  attr :day, Date, default: nil, doc: "the day picked, sent as `pick_day`"

  def next_days(%{today: today, time_zone: time_zone} = assigns) do
    dates = Date.range(today, Date.add(today, @days - 1))
    by_date = Enum.group_by(assigns.huddlz, &date(&1, time_zone))
    huddlz = Enum.flat_map(dates, &Map.get(by_date, &1, []))
    day = if Map.has_key?(by_date, assigns.day), do: assigns.day
    listed = if day, do: by_date[day], else: Enum.take(huddlz, @shown)

    assigns =
      assign(assigns,
        dates: dates,
        by_date: by_date,
        day: day,
        huddlz: huddlz,
        rsvps: huddlz |> Enum.map(& &1.rsvp_count) |> Enum.sum(),
        groups: huddlz |> Enum.uniq_by(& &1.group_id) |> length(),
        listed: Enum.chunk_by(listed, &date(&1, time_zone))
      )

    ~H"""
    <section id="coming-up" class="next-days" aria-labelledby="next-days-title">
      <div class="next-days-poster">
        <h2 id="next-days-title">Next 30 days</h2>
        <p class="next-days-count">
          <output aria-label="Scheduled huddlz">{length(@huddlz)}</output>
          {ngettext("huddl", "huddlz", length(@huddlz))}
        </p>
        <p>
          <output aria-label="Upcoming RSVPs">{@rsvps}</output>
          {ngettext("RSVP", "RSVPs", @rsvps)} so far
        </p>
        <p>
          <output aria-label="Upcoming groups">{@groups}</output>
          {ngettext("group", "groups", @groups)}
        </p>
        <.homes />
      </div>

      <.month dates={@dates} by_date={@by_date} today={@today} day={@day} />

      <div class="next-days-list">
        <div class="next-days-head">
          <h2 id="next-days-list-title" tabindex="-1">
            {if @day, do: Calendar.strftime(@day, "%a, %B %-d"), else: "Up next"}
          </h2>
          <button
            :if={@day}
            type="button"
            phx-click={JS.push("pick_day") |> JS.focus(to: "#next-days-list-title")}
          >
            Back to up next
          </button>
          <.link :if={is_nil(@day)} navigate={~p"/discover"}>
            Discover <.icon name="hero-arrow-up-right" class="size-4" />
          </.link>
        </div>
        <div aria-live="polite" class={@day && "is-one-day"}>
          <p :if={@huddlz == []} class="muted">Nothing scheduled in the next 30 days.</p>
          <div :for={[first | _] = huddlz <- @listed} class="next-days-day">
            <time datetime={date(first, @time_zone)}>
              {Calendar.strftime(date(first, @time_zone), "%b")}
              <b>{date(first, @time_zone).day}</b>
            </time>
            <div>
              <.link
                :for={huddl <- huddlz}
                navigate={~p"/groups/#{huddl.group.slug}/huddlz/#{huddl.id}"}
              >
                <span>{huddl.title}<small>{huddl.group.name}</small></span>
                <span>{going(huddl)}</span>
              </.link>
            </div>
          </div>
        </div>
      </div>
    </section>
    """
  end

  attr :dates, :any, required: true
  attr :by_date, :map, required: true
  attr :today, Date, required: true
  attr :day, Date, default: nil

  # Seven columns from Sunday. The dates covered go in the empty days before
  # today when there is room for them.
  defp month(assigns) do
    before = assigns.today |> Date.day_of_week(:sunday) |> Kernel.-(1)
    assigns = assign(assigns, before: before, beside?: before >= @room_for_dates)

    ~H"""
    <div class="next-days-month">
      <div class="next-days-week" aria-hidden="true">
        <span :for={name <- ~w(S M T W T F S)}>{name}</span>
      </div>
      <div class="next-days-week" role="group" aria-label={date_range(@dates, "%B")}>
        <span
          class="next-days-dates"
          aria-hidden="true"
          style={"grid-column: 1 / span #{if @beside?, do: @before, else: 7}"}
        >
          {date_range(@dates, "%B")}
        </span>
        <.day
          :for={date <- @dates}
          date={date}
          huddlz={length(Map.get(@by_date, date, []))}
          today?={date == @today}
          picked?={date == @day}
          style={date == @today && "grid-column: #{@before + 1}"}
        />
      </div>
      <p :if={Enum.any?(@dates, &Map.has_key?(@by_date, &1))}>
        One dot per huddl. Pick a day to see what's on.
      </p>
    </div>
    """
  end

  attr :date, Date, required: true
  attr :huddlz, :integer, required: true
  attr :today?, :boolean, required: true
  attr :picked?, :boolean, required: true
  attr :style, :any, required: true

  defp day(%{huddlz: 0} = assigns) do
    ~H"""
    <span class={["next-day", @today? && "is-today"]} style={@style}>{if @today?,
      do: "Today",
      else: @date.day}</span>
    """
  end

  defp day(assigns) do
    ~H"""
    <button
      type="button"
      class={["next-day", @today? && "is-today"]}
      style={@style}
      phx-click="pick_day"
      phx-value-day={@date}
      aria-pressed={to_string(@picked?)}
      aria-label={"#{Calendar.strftime(@date, "%A, %B %-d")}, #{ngettext("1 huddl", "%{count} huddlz", @huddlz)}"}
    >
      {if @today?, do: "Today", else: @date.day}
      <span class="next-days-dots"><i :for={_huddl <- 1..@huddlz}></i></span>
    </button>
    """
  end

  defp date(%{starts_at: starts_at}, time_zone),
    do: starts_at |> DateTime.shift_zone!(time_zone) |> DateTime.to_date()

  # "January 1 – 30", or "January 15 – February 13" across two months.
  defp date_range(%{first: first, last: last}, month) do
    until = if first.month == last.month, do: "%-d", else: "#{month} %-d"
    Calendar.strftime(first, "#{month} %-d") <> " – " <> Calendar.strftime(last, until)
  end

  defp going(%{max_attendees: nil, rsvp_count: count}), do: "#{count} going"
  defp going(%{max_attendees: room, rsvp_count: count}), do: "#{count} of #{room} going"
end
