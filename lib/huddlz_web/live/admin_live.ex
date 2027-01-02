defmodule HuddlzWeb.AdminLive do
  @moduledoc """
  The admin overview at `/admin`: what the next 30 days hold, then how huddlz
  as a whole has been doing over a period kept in the URL as `?period=`.
  """
  use HuddlzWeb, :live_view

  import HuddlzWeb.AdminLive.FeatureUse
  import HuddlzWeb.AdminLive.NextDays
  import HuddlzWeb.Components.BarChart

  alias Huddlz.Accounts
  alias Huddlz.Admin
  alias Huddlz.Communities.Periods
  alias HuddlzWeb.Layouts
  alias HuddlzWeb.Live.Helpers.BrowserTimeZone

  # `:app` first: it reads the role as it stands once the page is listening,
  # so the admin gate decides on the current role, not the one just loaded.
  on_mount {HuddlzWeb.LiveUserAuth, :app}
  on_mount {HuddlzWeb.LiveUserAuth, :admin_required}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Admin",
       time_zone: BrowserTimeZone.for_socket(socket),
       day: nil,
       chart: "joined"
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, socket |> assign(:period, Periods.parse_period(params["period"])) |> load()}
  end

  @impl true
  def handle_event("pick_day", params, socket) do
    day = params["day"] && Date.from_iso8601!(params["day"])
    # Picking the same day again is how to let go of it.
    {:noreply, assign(socket, :day, if(day != socket.assigns.day, do: day))}
  end

  def handle_event("pick_chart", %{"chart" => chart}, socket),
    do: {:noreply, assign(socket, :chart, chart)}

  @impl true
  def handle_info({news, _id}, socket) when news in [:account_changed, :report_changed],
    do: {:noreply, load(socket)}

  defp load(%{assigns: %{period: period, current_user: user, time_zone: time_zone}} = socket) do
    assign(socket,
      today: time_zone |> DateTime.now!() |> DateTime.to_date(),
      stats: Admin.platform_overview!(period, actor: user),
      open_report_count: Accounts.count_account_reports!(false, actor: user)
    )
  end

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        before: "in the #{Periods.period_label(assigns.period)} before",
        labels: Enum.map(assigns.stats.buckets, &elem(&1, 0))
      )

    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      unread_notification_count={@unread_notification_count}
      sidebar_owned_groups={@sidebar_owned_groups}
      active="admin"
      active_admin_section={:overview}
      open_report_count={@open_report_count}
    >
      <.page_head title="Overview" class="is-row">
        <:actions :if={@open_report_count > 0}>
          <.button navigate={~p"/admin/reports"}>
            <.icon name="hero-flag" class="size-4 text-[var(--danger)]" />
            {ngettext("1 open report", "%{count} open reports", @open_report_count)}
            <.icon name="hero-arrow-right" class="size-4" />
          </.button>
        </:actions>
      </.page_head>

      <div class="overview">
        <.next_days huddlz={@stats.coming_up} time_zone={@time_zone} today={@today} day={@day} />

        <section aria-labelledby="looking-back">
          <div class="looking-back">
            <div>
              <h2 id="looking-back">Looking back</h2>
              <p role="status">{period_dates(@stats, @period)} · UTC</p>
            </div>
            <.period_tabs
              periods={Periods.periods()}
              period={@period}
              path={&~p"/admin?period=#{&1}"}
            />
          </div>

          <div class="overview-pair">
            <.people stats={@stats} labels={@labels} chart={@chart} />
            <.feature_use stats={@stats} period={@period} />
          </div>

          <div id="group-activity" class="panel">
            <.panel_head title="Group activity" />
            <div class="figures is-wide">
              <.figure
                name="Huddlz held"
                label={ngettext("huddl held", "huddlz held", @stats.held.count)}
                value={@stats.held.count}
                detail={"#{@stats.held.previous} #{@before}"}
              />
              <.figure
                name="RSVPs made"
                label={ngettext("RSVP made", "RSVPs made", @stats.rsvps.count)}
                value={@stats.rsvps.count}
                detail={"#{@stats.rsvps.previous} #{@before}"}
              />
              <.figure
                name="Show rate"
                label="show rate"
                value={show_rate(@stats.turnout) || "—"}
                detail={counted(@stats.turnout)}
              />
              <.figure
                name="Groups that held a huddl"
                label={ngettext("group held a huddl", "groups held a huddl", @stats.groups.held)}
                value={@stats.groups.held}
                detail={"#{count_groups(@stats.groups.count)} now · #{@stats.groups.started} started"}
              />
            </div>
            <details id="turnout-and-held" phx-mounted={JS.ignore_attributes("open")}>
              <summary>
                <span>Turnout and huddlz held</span>
                <.icon name="hero-chevron-down" class="size-4" />
              </summary>
              <div class="fold overview-pair">
                <div>
                  <h3>
                    {ngettext("1 huddl held", "%{count} huddlz held", @stats.held.count)} · {@stats.held.cancelled} cancelled
                  </h3>
                  <.bar_chart
                    id="held-chart"
                    title="Huddlz held"
                    labels={@labels}
                    values={@stats.held.over_time}
                  />
                  <p class="bars-note">{bars_note(@stats)}</p>
                </div>
                <div>
                  <.counts
                    title="Did organizers count who came?"
                    rows={[
                      {"Counted", @stats.turnout.counted},
                      {"Skipped it", @stats.turnout.skipped},
                      {"Didn't answer", @stats.turnout.unanswered}
                    ]}
                  />
                  <p>The show rate only uses the huddlz where someone counted.</p>
                </div>
              </div>
            </details>
          </div>

          <.active_groups active={@stats.active_groups} period={@period} />
          <.how_we_count stats={@stats} period={@period} />
        </section>
      </div>
    </Layouts.app>
    """
  end

  # ─── People ───────────────────────────────────────────────────────────

  attr :stats, :map, required: true
  attr :labels, :list, required: true
  attr :chart, :string, required: true

  defp people(%{stats: %{people: people, active: active}} = assigns) do
    assigns = assign(assigns, people: people, active: active)

    ~H"""
    <div id="people" class="panel">
      <.panel_head title="People">
        <span class="panel-sub">
          <output aria-label="People">{@people.count}</output> confirmed now
        </span>
      </.panel_head>
      <div class="figures">
        <.figure
          label="Joined"
          value={@people.joined.count}
          detail={was(@people.joined, @stats.starts_on)}
        />
        <.figure
          label="Deleted accounts"
          value={@people.deleted.count}
          detail={was(@people.deleted, @stats.starts_on)}
        />
        <.figure
          name="Active people"
          label="Active"
          value={@active.count}
          detail={was(@active, @stats.starts_on)}
        />
      </div>
      <.unfold for="people-over-time">See it over time</.unfold>
      <div id="people-over-time">
        <div class="bars-head">
          <form id="people-chart-choice" phx-change="pick_chart">
            <label for="people-chart-select" class="sr-only">Chart</label>
            <select id="people-chart-select" name="chart">
              <option value="joined" selected={@chart == "joined"}>Joined and deleted</option>
              <option value="active" selected={@chart == "active"}>Active people</option>
            </select>
            <.icon name="hero-chevron-down" class="size-4" />
          </form>
          <div :if={@chart == "joined"} class="legend" aria-hidden="true">
            <span><i class="sq room"></i>Joined</span>
            <span><i class="sq left"></i>Deleted</span>
          </div>
        </div>
        <.bar_chart
          :if={@chart == "joined"}
          id="joined-chart"
          title="People who joined and deleted their account"
          labels={@labels}
          values={@people.joined.over_time}
          unit="joined"
          below={@people.deleted.over_time}
          below_unit="deleted"
        />
        <.bar_chart
          :if={@chart == "active"}
          id="active-chart"
          title="Active people"
          labels={@labels}
          values={@active.over_time}
        />
        <p class="bars-note">{bars_note(@stats)}</p>
      </div>
    </div>
    """
  end

  # A figure is compared only with a period measured all the way through. One
  # that began before anyone measured says since when instead.
  defp was(%{previous: previous}, _starts_on) when is_integer(previous), do: "was #{previous}"

  defp was(%{measured_from: from}, starts_on),
    do: if(Date.after?(from, starts_on), do: "since #{short_date(from)}")

  # ─── Most active groups ───────────────────────────────────────────────

  attr :active, :map, required: true
  attr :period, :string, required: true

  defp active_groups(assigns) do
    ~H"""
    <div id="active-groups-panel" class="panel">
      <.panel_head title="Most active groups">
        <span :if={@active.ranked > length(@active.groups)} class="panel-sub">
          Top {length(@active.groups)} of {@active.ranked}
        </span>
      </.panel_head>
      <p :if={@active.groups == []} class="muted">No group held a huddl in this period.</p>
      <.unfold :if={@active.groups != []} for="active-groups">See the ranking</.unfold>
      <div :if={@active.groups != []} id="active-groups">
        <p class="panel-sub">By RSVPs for huddlz held in this period</p>
        <table>
          <thead>
            <tr>
              <th>Group</th>
              <th>RSVPs</th>
              <th>huddlz</th>
              <th>Show rate</th>
              <th>Members</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={group <- @active.groups} id={"active-group-#{group.id}"}>
              <th scope="row">
                <.link navigate={~p"/groups/#{group.slug}"}>{group.name}</.link>
              </th>
              <td data-unit={ngettext("RSVP", "RSVPs", group.rsvps)}>
                <i style={"--share: #{share(group, @active.groups)}"}></i>
                <output aria-label={"RSVPs for #{group.name}"}>{group.rsvps}</output>
              </td>
              <td data-unit={ngettext("huddl", "huddlz", group.held)}>
                <output aria-label={"Huddlz held for #{group.name}"}>{group.held}</output>
              </td>
              <td data-unit={group.show_rate && "show rate"}>
                <output aria-label={"Show rate for #{group.name}"}>
                  {show_rate(group) || "Not counted"}
                </output>
              </td>
              <td data-unit={ngettext("member", "members", group.members)}>
                <output aria-label={"Members for #{group.name}"}>{group.members}</output>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
      <p :if={@active.quiet > 0} class="quiet-groups">
        <b>{count_groups(@active.quiet)}</b>
        held nothing in these {Periods.period_label(@period)}. {never_held(@active)}
      </p>
    </div>
    """
  end

  # Out of the busiest group's RSVPs, which fill the column.
  defp share(_group, [%{rsvps: 0} | _rest]), do: 0
  defp share(%{rsvps: rsvps}, [%{rsvps: most} | _rest]), do: round(rsvps * 100 / most)

  defp never_held(%{never_held: 0}), do: nil
  defp never_held(%{never_held: 1, quiet: 1}), do: "It never has."
  defp never_held(%{never_held: count, quiet: count}), do: "None of them ever has."

  defp never_held(%{never_held: count}),
    do: ngettext("1 of them never has.", "%{count} of them never have.", count)

  # ─── How we count ─────────────────────────────────────────────────────

  attr :stats, :map, required: true
  attr :period, :string, required: true

  defp how_we_count(assigns) do
    ~H"""
    <details id="how-we-count" phx-mounted={JS.ignore_attributes("open")}>
      <summary>
        <.icon name="hero-information-circle" class="size-5" />
        <span>How we count</span>
        <.icon name="hero-chevron-down" class="size-4" />
      </summary>
      <div class="fold overview-pair">
        <div>
          <h3>Which groups?</h3>
          <p>
            Public groups and private groups you own or organize. Current totals leave out archived groups. Copies include all groups.
          </p>
        </div>
        <div>
          <h3>Which days?</h3>
          <p>
            Days end at midnight UTC, and today counts so far. We compare with the complete period before.
            <span :if={@period == "12m"}>12 months covers this month and the previous eleven.</span>
            The next 30 days use the time zone you're in.
          </p>
        </div>
        <div>
          <h3>Joined and deleted</h3>
          <p>
            Only confirmed accounts count here: as joined on the day they signed up, and as deleted on the day they were deleted. Deleted accounts aren't part of the people confirmed now.
            <span :if={@stats.people.estimated > 0}>
              {ngettext(
                "1 account signed up before we recorded dates, so it isn't counted as joined.",
                "%{count} accounts signed up before we recorded dates, so they aren't counted as joined.",
                @stats.people.estimated
              )}
            </span>
          </p>
        </div>
        <div>
          <h3>Active people</h3>
          <p>
            Each person who used huddlz while signed in counts once, even if they only browsed. We started measuring on {Calendar.strftime(
              @stats.active.measured_from,
              "%b %-d, %Y"
            )}.
          </p>
        </div>
        <div>
          <h3>Feature use</h3>
          <p>
            Opening the Neighborhood watch counts once per person for the period. Open a feature above to see how it's counted.
          </p>
        </div>
        <div>
          <h3>Held, RSVPs and show rate</h3>
          <p>
            Held means a published huddl ended without being cancelled. RSVPs count when they still stand, and a waitlist spot counts once it becomes an RSVP. The show rate is everyone who came divided by everyone who RSVPd, only for huddlz where the organizer counted.
          </p>
        </div>
      </div>
    </details>
    """
  end

  # ─── Shared pieces ────────────────────────────────────────────────────

  attr :label, :string, required: true

  attr :name, :string,
    default: nil,
    doc: "names the figure when its label needs the card around it"

  attr :value, :any, required: true
  attr :detail, :string, default: nil

  defp figure(assigns) do
    ~H"""
    <div>
      <output aria-label={@name || @label}>{@value}</output>
      {@label}
      <small :if={@detail}>{@detail}</small>
    </div>
    """
  end

  attr :for, :string, required: true, doc: "the id of what it shows"
  slot :inner_block, required: true

  # Shown only where the card is narrow; with room to spare its contents are
  # always there.
  defp unfold(assigns) do
    ~H"""
    <button
      type="button"
      class="unfold"
      aria-expanded="false"
      aria-controls={@for}
      phx-click={JS.toggle_attribute({"aria-expanded", "true", "false"})}
    >
      <span>{render_slot(@inner_block)}</span>
      <.icon name="hero-chevron-down" class="size-4" />
    </button>
    """
  end

  defp period_dates(%{starts_on: from, ends_on: to}, period) do
    format = if period == "12m", do: "%b %Y", else: "%b %-d"
    "#{Calendar.strftime(from, format)} – #{Calendar.strftime(to, format)}"
  end

  # The last bar runs up to today, so it covers less than the others.
  defp bars_note(%{buckets: buckets, ends_on: today, unit: unit}) do
    {_label, from, _to} = List.last(buckets)
    days = Date.diff(today, DateTime.to_date(from)) + 1
    "#{every(unit)} · Last bar covers #{ngettext("1 day", "%{count} days", days)}"
  end

  defp every(:week), do: "Every week"
  defp every(:fortnight), do: "Every 2 weeks"
  defp every(:month), do: "Every month"

  defp show_rate(%{show_rate: nil}), do: nil
  defp show_rate(%{show_rate: rate}), do: "#{rate}%"

  defp counted(%{counted: 0}), do: "No turnout recorded yet"

  defp counted(%{counted: counted}),
    do: ngettext("From 1 counted huddl", "From %{count} counted huddlz", counted)

  defp count_groups(count), do: ngettext("1 group", "%{count} groups", count)
end
