defmodule HuddlzWeb.AdminLive do
  @moduledoc """
  The admin overview at `/admin`: how huddlz as a whole is doing, over a
  period kept in the URL as `?period=`.
  """
  use HuddlzWeb, :live_view

  import HuddlzWeb.Components.HeldChart
  import HuddlzWeb.Components.Sparkline

  alias Huddlz.Accounts
  alias Huddlz.Admin
  alias Huddlz.Communities.Periods
  alias HuddlzWeb.Components.Card
  alias HuddlzWeb.HuddlSchedule
  alias HuddlzWeb.Layouts

  # `:app` first: it reads the role as it stands once the page is listening,
  # so the admin gate decides on the current role, not the one just loaded.
  on_mount {HuddlzWeb.LiveUserAuth, :app}
  on_mount {HuddlzWeb.LiveUserAuth, :admin_required}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Admin")
     |> assign(
       :open_report_count,
       Accounts.count_account_reports!(false, actor: socket.assigns.current_user)
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    period = Periods.parse_period(params["period"])
    stats = Admin.platform_overview!(period, actor: socket.assigns.current_user)
    {:noreply, assign(socket, period: period, stats: stats)}
  end

  @impl true
  def render(assigns) do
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
      <div class="page-head">
        <div>
          <h1>Overview</h1>
          <p>Account growth across huddlz, plus public groups and private groups you organize.</p>
        </div>
        <div class="actions">
          <nav id="overview-period" class="cal-view-tabs" aria-label="Period">
            <.link
              :for={{key, label} <- Periods.periods()}
              patch={~p"/admin?period=#{key}"}
              class={["scope-tab", key == @period && "is-active"]}
              aria-current={if key == @period, do: "page"}
            >
              {label}
            </.link>
          </nav>
        </div>
      </div>

      <p id="overview-summary-scope" class="mb-3 text-sm text-[var(--muted)]">
        People counts confirmed accounts; groups excludes archived groups. Both are current totals.
        Active people counts signed-in people who used huddlz on a day in the period.
        Days end at midnight UTC; today is included so far. Comparisons use complete preceding periods.
        <span :if={@period == "12m"}>12 months covers this month and the previous eleven.</span>
      </p>
      <div class="kpis platform" aria-describedby="overview-summary-scope">
        <div id="kpi-people" class="kpi">
          <div class="label">People</div>
          <output class="value block" aria-label="People">{@stats.people.count}</output>
          <div class={["delta", @stats.people.joined == 0 && "muted"]}>
            {people_delta(@stats.people, @period)}
          </div>
          <.sparkline id="spark-people" points={@stats.people.spark} />
        </div>
        <div id="kpi-active" class="kpi">
          <div class="label">Active people</div>
          <output
            class={["value block", is_nil(@stats.active.measured_from) && "muted"]}
            aria-label="Active people"
          >
            {active_value(@stats.active)}
          </output>
          <div class={["delta", active_delta_class(@stats.active)]}>
            {active_delta(@stats.active, @period)}
          </div>
          <.sparkline id="spark-active" points={@stats.active.spark} />
        </div>
        <div id="kpi-groups" class="kpi">
          <div class="label">Groups</div>
          <output class="value block" aria-label="Groups">{@stats.groups.count}</output>
          <div class={["delta", groups_delta_class(@stats.groups)]}>
            {groups_delta(@stats.groups)}
          </div>
          <.sparkline id="spark-groups" points={@stats.groups.spark} />
        </div>
        <div id="kpi-huddlz" class="kpi">
          <div class="label">Huddlz held</div>
          <output class="value block" aria-label="Huddlz held">{@stats.held.count}</output>
          <div class={["delta", period_delta_class(@stats.held)]}>
            {period_delta(@stats.held, @period)}
          </div>
          <.sparkline id="spark-huddlz" points={@stats.held.spark} />
        </div>
        <div id="kpi-rsvps" class="kpi">
          <div class="label">RSVPs</div>
          <output class="value block" aria-label="RSVPs">{@stats.rsvps.count}</output>
          <div class={["delta", period_delta_class(@stats.rsvps)]}>
            {period_delta(@stats.rsvps, @period)}
          </div>
          <.sparkline id="spark-rsvps" points={@stats.rsvps.spark} />
        </div>
        <div id="kpi-showrate" class="kpi">
          <div class="label">Show rate</div>
          <output
            class={["value block", @stats.turnout.counted == 0 && "muted"]}
            aria-label="Show rate"
          >
            {show_rate_value(@stats.turnout)}
          </output>
          <div class={["delta", @stats.turnout.counted == 0 && "muted"]}>
            {show_rate_delta(@stats.turnout)}
          </div>
          <.sparkline id="spark-showrate" points={@stats.turnout.spark} />
        </div>
      </div>

      <p :if={@stats.people.estimated > 0} class="mb-4 text-sm text-[var(--muted)]">
        {estimated_signups(@stats.people.estimated)}
      </p>

      <div class="overview-row">
        <div id="held-panel" class="panel">
          <div class="panel-head">
            <div>
              <h2>Huddlz held</h2>
              <div class="panel-sub">{held_sub(@stats.held.unit)}</div>
            </div>
            <div class="stat">
              <span class="big">{@stats.held.count}</span>
              <span class="cmp">{period_delta(@stats.held, @period)}</span>
            </div>
          </div>
          <p :if={quiet?(@stats.held)} class="muted">
            No huddl ended in this period. Once one does, it will show here.
          </p>
          <div :if={!quiet?(@stats.held)} class="held-chart-wrap">
            <.held_chart
              id="held-chart"
              class="wide-only"
              unit={@stats.held.unit}
              buckets={@stats.held.buckets}
            />
            <.held_chart
              id="held-chart-compact"
              class="compact-only"
              width={360}
              compact
              unit={@stats.held.unit}
              buckets={Enum.take(@stats.held.buckets, -5)}
            />
            <div class="legend">
              <span><i class="sq room"></i>Held</span>
              <span :if={@stats.held.cancelled > 0}><i class="sq none"></i>Cancelled</span>
            </div>
          </div>
        </div>

        <div id="coverage-panel" class="panel">
          <div class="panel-head">
            <div>
              <h2>Turnout coverage</h2>
              <div class="panel-sub">{coverage_sub(@stats.turnout)}</div>
            </div>
          </div>
          <p :if={@stats.turnout.past == 0} class="muted">
            No huddl ended in this period, so there was nothing to count.
          </p>
          <div :if={@stats.turnout.past > 0} class="coverage">
            <div class="coverage-bar" role="img" aria-label={coverage_label(@stats.turnout)}>
              <span
                class="counted"
                style={"width: #{share(@stats.turnout.counted, @stats.turnout.past)}%"}
              ></span>
              <span
                class="skipped"
                style={"width: #{share(@stats.turnout.skipped, @stats.turnout.past)}%"}
              ></span>
              <span
                class="unanswered"
                style={"width: #{share(@stats.turnout.unanswered, @stats.turnout.past)}%"}
              ></span>
            </div>
            <div class="coverage-rows">
              <.coverage_row
                kind="counted"
                label="Counted"
                count={@stats.turnout.counted}
                of={@stats.turnout.past}
              />
              <.coverage_row
                kind="skipped"
                label="Skipped by the organizer"
                count={@stats.turnout.skipped}
                of={@stats.turnout.past}
              />
              <.coverage_row
                kind="unanswered"
                label="Not answered"
                count={@stats.turnout.unanswered}
                of={@stats.turnout.past}
              />
            </div>
            <p class="coverage-note">The show rate is measured over the counted huddlz only.</p>
          </div>
        </div>
      </div>

      <div class="overview-row">
        <div id="active-groups-panel" class="panel">
          <div class="panel-head">
            <div>
              <h2>Most active groups</h2>
              <div class="panel-sub">
                By RSVPs for huddlz held in the period. Show rate is over the group's counted huddlz.
              </div>
            </div>
            <span :if={@stats.active_groups.groups != []} class="panel-sub panel-count">
              {length(@stats.active_groups.groups)} of {@stats.active_groups.ranked}
            </span>
          </div>
          <p :if={@stats.active_groups.groups == []} class="muted">
            No group held a huddl in this period.
          </p>
          <table :if={@stats.active_groups.groups != []} id="active-groups" class="group-table">
            <thead>
              <tr>
                <th>Group</th>
                <th class="n">Huddlz</th>
                <th class="n">RSVPs</th>
                <th class="n">Show rate</th>
                <th class="n">Members</th>
              </tr>
            </thead>
            <tbody>
              <tr
                :for={{group, idx} <- Enum.with_index(@stats.active_groups.groups)}
                id={"active-group-#{group.id}"}
              >
                <td data-label="Group">
                  <.link navigate={~p"/groups/#{group.slug}"} class="group-name">
                    <span class={["group-mark", group_mark_variant(idx)]}>
                      {Card.group_initials(group.name)}
                    </span>
                    {group.name}
                  </.link>
                </td>
                <td class="n" data-label="Huddlz" data-one={group.held == 1 || nil}>
                  <output aria-label={"Huddlz held for #{group.name}"}>{group.held}</output>
                </td>
                <td class="n" data-label="RSVPs" data-one={group.rsvps == 1 || nil}>
                  <output aria-label={"RSVPs for #{group.name}"}>{group.rsvps}</output>
                </td>
                <td class={["n", is_nil(group.show_rate) && "muted"]} data-label="Show rate">
                  <output aria-label={"Show rate for #{group.name}"}>{show_rate_value(group)}</output>
                </td>
                <td class="n" data-label="Members" data-one={group.members == 1 || nil}>
                  <output aria-label={"Members for #{group.name}"}>{group.members}</output>
                </td>
              </tr>
            </tbody>
          </table>
          <p :if={@stats.active_groups.quiet > 0} class="note-line">
            <.icon name="hero-calendar" class="size-4" />
            <span>{quiet_groups_line(@stats.active_groups, @period)}</span>
          </p>
        </div>

        <div id="coming-up" class="panel">
          <div class="panel-head">
            <div>
              <h2>Coming up</h2>
              <div class="panel-sub">The next {@stats.coming_up.days} days across the platform</div>
            </div>
            <.link navigate={~p"/discover"} class="pill">Discover</.link>
          </div>
          <p :if={@stats.coming_up.count == 0} class="muted">
            Nothing scheduled in the next {@stats.coming_up.days} days.
          </p>
          <div :if={@stats.coming_up.count > 0}>
            <div class="stat-row">
              <div id="coming-up-huddlz" class="stat">
                <output class="big" aria-label="Scheduled huddlz">{@stats.coming_up.count}</output>
                <span class="cmp">{if @stats.coming_up.count == 1, do: "huddl", else: "huddlz"} scheduled</span>
              </div>
              <div id="coming-up-rsvps" class="stat">
                <output class="big" aria-label="Upcoming RSVPs">{@stats.coming_up.rsvps}</output>
                <span class="cmp">RSVPs so far</span>
              </div>
              <div id="coming-up-groups" class="stat">
                <output class="big" aria-label="Upcoming groups">{@stats.coming_up.groups}</output>
                <span class="cmp">{if @stats.coming_up.groups == 1, do: "group", else: "groups"}</span>
              </div>
            </div>
            <div class="upcoming">
              <div :for={huddl <- @stats.coming_up.next} class="upcoming-row">
                <span class="upcoming-date">{HuddlSchedule.short_date(huddl)}</span>
                <span class="upcoming-copy">
                  <.link navigate={~p"/groups/#{huddl.group.slug}/huddlz/#{huddl.id}"}>
                    {huddl.title}
                  </.link>
                  <small>{huddl.group.name}</small>
                </span>
                <span class="upcoming-count">{signups_figure(huddl)}</span>
              </div>
            </div>
          </div>
        </div>
      </div>

      <div id="drop-ins" class="panel">
        <div class="panel-head">
          <div>
            <h2>Drop-ins</h2>
            <div class="panel-sub">{drop_ins_sub(@stats.drop_ins)}</div>
          </div>
        </div>
        <p :if={@stats.drop_ins.rsvps == 0} class="muted">
          No RSVPs came from people who weren't members of the group in this period.
        </p>
        <div :if={@stats.drop_ins.rsvps > 0} class="stat">
          <output class="big" aria-label="RSVPs from people who weren't members">
            {@stats.drop_ins.rsvps}
          </output>
          <span class="cmp">{drop_ins_headline(@stats.drop_ins)}</span>
        </div>
        <div :if={@stats.drop_ins.rsvps > 0} class="drop-ins-grid">
          <div id="drop-ins-next" class="coverage counts">
            <h3>What they did next</h3>
            <div class="coverage-bar" role="img" aria-label={next_label(@stats.drop_ins.next)}>
              <span
                :for={{kind, _label, count} <- next_rows(@stats.drop_ins.next)}
                class={kind}
                style={"width: #{share(count, next_total(@stats.drop_ins.next))}%"}
              ></span>
            </div>
            <div class="coverage-rows">
              <.count_row
                :for={{kind, label, count} <- next_rows(@stats.drop_ins.next)}
                kind={kind}
                label={label}
                count={count}
              />
            </div>
          </div>
          <div id="drop-ins-sources" class="coverage counts">
            <h3>{join_sources_title(@stats.drop_ins.next.joined)}</h3>
            <p :if={@stats.drop_ins.next.joined == 0} class="muted">
              None of them has joined a group yet.
            </p>
            <div :if={@stats.drop_ins.next.joined > 0} class="coverage-rows">
              <.count_row
                :for={%{source: source, count: count} <- ranked_sources(@stats.drop_ins.join_sources)}
                label={join_source_label(source)}
                count={count}
              />
            </div>
          </div>
          <div id="drop-ins-suggestions" class="coverage counts">
            <h3>{suggestions_title(@stats.drop_ins.suggestions.emailed)}</h3>
            <p :if={@stats.drop_ins.suggestions.emailed == 0} class="muted">
              The suggestion goes out once per group, a day after the huddl.
            </p>
            <div
              :if={@stats.drop_ins.suggestions.emailed > 0}
              class="coverage-bar"
              role="img"
              aria-label={suggestions_label(@stats.drop_ins.suggestions)}
            >
              <span
                :for={{kind, _label, count} <- suggestion_rows(@stats.drop_ins.suggestions)}
                class={kind}
                style={"width: #{share(count, @stats.drop_ins.suggestions.emailed)}%"}
              ></span>
            </div>
            <div :if={@stats.drop_ins.suggestions.emailed > 0} class="coverage-rows">
              <.count_row
                :for={{kind, label, count} <- suggestion_rows(@stats.drop_ins.suggestions)}
                kind={kind}
                label={label}
                count={count}
              />
            </div>
          </div>
        </div>
        <p :if={@stats.drop_ins.rsvps > 0} class="coverage-note">
          What they did next is counted once per person per group, from their first RSVP of the period. Joining wins over RSVPing again.
        </p>
      </div>

      <div id="copies" class="panel">
        <div class="panel-head">
          <div>
            <h2>Copies</h2>
            <div class="panel-sub">{copies_sub(@stats.copies)}</div>
          </div>
        </div>
        <p :if={@stats.copies.count == 0} class="muted">
          No huddlz were copied in this period.{copies_previous(@stats.copies, @period, " ")}
        </p>
        <div :if={@stats.copies.count > 0} class="copies-grid">
          <div class="stat">
            <output class="big" aria-label="Huddlz copied">{@stats.copies.count}</output>
            <span class="cmp">{copies_headline(@stats.copies, @period)}</span>
          </div>
          <div id="copies-sources" class="coverage counts">
            <h3>What they copied</h3>
            <div class="coverage-bar" role="img" aria-label={copy_sources_label(@stats.copies)}>
              <span
                :for={{kind, _label, count} <- copy_source_rows(@stats.copies)}
                class={kind}
                style={"width: #{share(count, @stats.copies.count)}%"}
              ></span>
            </div>
            <div class="coverage-rows">
              <.count_row
                :for={{kind, label, count} <- copy_source_rows(@stats.copies)}
                kind={kind}
                label={label}
                count={count}
              />
            </div>
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end

  attr :kind, :string, default: nil
  attr :label, :string, required: true
  attr :count, :integer, required: true

  # A count with no share beside it: the Drop-ins panel shows counts only.
  defp count_row(assigns) do
    ~H"""
    <div class={["coverage-row", is_nil(@kind) && "plain"]}>
      <i :if={@kind} class={["sq", @kind]}></i>
      <span>{@label}</span>
      <output aria-label={@label}>{@count}</output>
    </div>
    """
  end

  attr :kind, :string, required: true
  attr :label, :string, required: true
  attr :count, :integer, required: true
  attr :of, :integer, required: true

  defp coverage_row(assigns) do
    ~H"""
    <div class="coverage-row">
      <i class={["sq", @kind]}></i>
      <span>{@label}</span>
      <b>{@count}</b>
      <small>{share(@count, @of)}%</small>
    </div>
    """
  end

  defp share(_count, 0), do: 0
  defp share(count, of), do: round(count * 100 / of)

  defp coverage_label(%{counted: counted, skipped: skipped, unanswered: unanswered}),
    do: "#{counted} counted, #{skipped} skipped, #{unanswered} not answered"

  defp coverage_sub(%{past: 0}), do: "What organizers did with the turnout prompt after a huddl"

  defp coverage_sub(%{past: past}),
    do:
      "What organizers did with the turnout prompt after the #{past} #{if past == 1, do: "huddl", else: "huddlz"} that ended."

  # ─── Copies ───────────────────────────────────────────────────────────

  # Unlike the other panels, Copies counts every group (ADR-0004), so the
  # subtitle says so before anyone compares it with them.
  defp copies_sub(%{measured_since: nil}),
    do:
      "Huddlz organizers made by copying another huddl. " <>
        "Across every group, private ones included. Counts, not rates."

  defp copies_sub(%{measured_since: from}) do
    "Huddlz organizers made by copying another huddl. " <>
      "Across every group, private ones included. Counts, not rates. " <>
      "Measured since #{measured_since(from, Date.utc_today())}."
  end

  defp copies_headline(%{count: count, organizers: organizers, groups: groups} = copies, period) do
    "#{if count == 1, do: "huddl", else: "huddlz"} copied by " <>
      "#{organizers} #{if organizers == 1, do: "organizer", else: "organizers"} in " <>
      "#{groups} #{if groups == 1, do: "group", else: "groups"}" <>
      copies_previous(copies, period, " · ")
  end

  # The period before is compared only when the records cover all of it.
  defp copies_previous(%{previous: nil}, _period, _separator), do: ""

  defp copies_previous(%{previous: previous}, period, separator),
    do: "#{separator}#{previous} in the previous #{Periods.period_label(period)}"

  # Only copies made before source timing was recorded lack it, so that row
  # shows only while such copies fall in the period.
  defp copy_source_rows(copies) do
    [
      {"copied-past", "Copied from a past huddl", copies.past},
      {"copied-upcoming", "Copied from an upcoming huddl", copies.upcoming}
    ] ++ if(copies.unknown > 0, do: [unknown_copy_row(copies)], else: [])
  end

  defp unknown_copy_row(copies),
    do: {"copy-unknown", "Source timing unavailable", copies.unknown}

  defp copy_sources_label(%{unknown: 0} = copies),
    do: "#{copies.past} copied from a past huddl, #{copies.upcoming} from an upcoming huddl"

  defp copy_sources_label(copies),
    do:
      "#{copies.past} copied from a past huddl, #{copies.upcoming} from an upcoming huddl, #{copies.unknown} with source timing unavailable"

  # ─── Drop-ins ─────────────────────────────────────────────────────────

  defp drop_ins_sub(%{measured_since: nil}),
    do: "People who RSVPd to a huddl of a group they hadn't joined. Counts, not rates."

  defp drop_ins_sub(%{measured_since: from}) do
    "People who RSVPd to a huddl of a group they hadn't joined. Counts, not rates. " <>
      "Measured since #{measured_since(from, Date.utc_today())}."
  end

  defp drop_ins_headline(%{rsvps: rsvps, total_rsvps: total, people: people, groups: groups}) do
    from =
      if rsvps == 1,
        do: "came from a person who wasn't a member of the group",
        else: "came from people who weren't members of the group"

    "of #{total} #{if total == 1, do: "RSVP", else: "RSVPs"} #{from} · " <>
      "#{people} #{if people == 1, do: "person", else: "people"} across " <>
      "#{groups} #{if groups == 1, do: "group", else: "groups"}"
  end

  defp next_rows(next) do
    [
      {"joined", "Joined the group", next.joined},
      {"rsvped-again", "RSVPd again without joining", next.rsvped_again},
      {"nothing", "Haven't RSVPd again", next.nothing}
    ]
  end

  defp next_total(next), do: next.joined + next.rsvped_again + next.nothing

  defp next_label(next),
    do:
      "#{next.joined} joined the group, #{next.rsvped_again} RSVPd again without joining, " <>
        "#{next.nothing} haven't RSVPd again"

  defp join_sources_title(1), do: "Where the 1 join came from"
  defp join_sources_title(joined), do: "Where the #{joined} joins came from"

  # Most joins first; joins with no recorded source stay last.
  defp ranked_sources(sources) do
    {recorded, unrecorded} = Enum.split_with(sources, & &1.source)
    Enum.sort_by(recorded, &(-&1.count)) ++ unrecorded
  end

  defp join_source_label(:huddl_page), do: "The huddl page"
  defp join_source_label(:groups_page), do: "The groups page"
  defp join_source_label(:group_page), do: "The group page"
  defp join_source_label(:join_suggestion_email), do: "The join suggestion email"

  defp join_source_label(:join_suggestion_notification),
    do: "The join suggestion in notifications"

  defp join_source_label(:rsvp_confirmation_email), do: "The RSVP confirmation email"
  defp join_source_label(nil), do: "No recorded source"

  defp suggestions_title(0), do: "No suggestions to join were emailed"
  defp suggestions_title(1), do: "1 suggestion to join was emailed"
  defp suggestions_title(emailed), do: "#{emailed} suggestions to join were emailed"

  defp suggestion_rows(suggestions) do
    [
      {"joined", "Joined since", suggestions.joined},
      {"dismissed", "Chose Not now", suggestions.dismissed},
      {"turned-off", "Turned the email off", suggestions.turned_off},
      {"nothing", "Nothing yet", suggestions.nothing}
    ]
  end

  defp suggestions_label(suggestions),
    do:
      "#{suggestions.joined} joined since, #{suggestions.dismissed} chose Not now, " <>
        "#{suggestions.turned_off} turned the email off, #{suggestions.nothing} nothing yet"

  defp quiet?(%{count: 0, cancelled: 0}), do: true
  defp quiet?(_held), do: false

  defp held_sub(:month), do: "Published huddlz that ended in each month. Dashed means cancelled."

  defp held_sub(:fortnight),
    do: "Published huddlz that ended in each fortnight. Dashed means cancelled."

  defp held_sub(:week), do: "Published huddlz that ended in each week. Dashed means cancelled."

  defp quiet_groups_line(%{quiet: quiet, never_held: never}, period) do
    label = Periods.period_label(period)
    groups = if quiet == 1, do: "group", else: "groups"
    held = "#{quiet} #{groups} held nothing in these #{label}"

    case never do
      0 -> held <> "."
      1 -> held <> "; 1 of them has never held a huddl."
      n -> held <> "; #{n} of them have never held a huddl."
    end
  end

  defp group_mark_variant(idx) do
    case rem(idx, 3) do
      0 -> ""
      1 -> "mark-magenta"
      2 -> "mark-warm"
    end
  end

  defp signups_figure(%{capacity: nil, rsvp_count: count}), do: "#{count}"
  defp signups_figure(%{capacity: capacity, rsvp_count: count}), do: "#{count} / #{capacity}"

  # KPI deltas read as a sentence; a zero is quiet, never a warning.
  defp people_delta(%{joined: 0}, period),
    do: "No recorded sign-ups in #{Periods.period_label(period)}"

  defp people_delta(%{joined: n}, period), do: "+#{n} recorded in #{Periods.period_label(period)}"

  # Active people compares only against a fully measured previous period;
  # before that the line says when measuring began.
  defp active_value(%{measured_from: nil}), do: "—"
  defp active_value(%{count: count}), do: count

  defp active_delta(%{measured_from: nil}, _period), do: "Not measured yet"
  defp active_delta(%{count: 0, previous: nil}, _period), do: "No one yet"

  defp active_delta(%{previous: nil, measured_from: from}, _period),
    do: "Measured since #{measured_since(from, Date.utc_today())}"

  defp active_delta(%{count: 0}, _period), do: "No one in this period"
  defp active_delta(active, period), do: period_delta(active, period)

  defp active_delta_class(%{measured_from: nil}), do: "muted"
  defp active_delta_class(%{previous: nil}), do: "muted"
  defp active_delta_class(active), do: period_delta_class(active)

  # A no-break space keeps the date on one line inside the tile.
  defp measured_since(from, %Date{year: year}) do
    Calendar.strftime(from, if(from.year == year, do: "%b\u00a0%-d", else: "%b\u00a0%-d, %Y"))
  end

  defp estimated_signups(1), do: "1 account has an estimated sign-up date, excluded from growth."

  defp estimated_signups(n),
    do: "#{n} accounts have estimated sign-up dates, excluded from growth."

  defp period_delta(%{count: 0}, _period), do: "Nothing in this period"

  defp period_delta(%{previous: 0}, period),
    do: "None in the previous #{Periods.period_label(period)}"

  defp period_delta(%{count: count, previous: previous}, period) do
    change = round((count - previous) * 100 / previous)
    sign = if change < 0, do: "−", else: "+"
    "#{sign}#{abs(change)}% vs previous #{Periods.period_label(period)}"
  end

  defp period_delta_class(%{count: 0}), do: "muted"
  defp period_delta_class(%{previous: 0}), do: "muted"
  defp period_delta_class(%{count: count, previous: previous}) when count < previous, do: "muted"
  defp period_delta_class(_figure), do: nil

  defp groups_delta(%{started: 0, held: 0}), do: "Nothing in this period"

  defp groups_delta(%{started: started, held: held}),
    do: "+#{started} started · #{held} held a huddl"

  defp groups_delta_class(%{started: 0, held: 0}), do: "muted"
  defp groups_delta_class(_groups), do: nil

  defp show_rate_value(%{show_rate: nil}), do: "—"
  defp show_rate_value(%{show_rate: rate}), do: "#{rate}%"

  defp show_rate_delta(%{counted: 0}), do: "No turnout recorded yet"

  defp show_rate_delta(%{counted: counted, past: past}),
    do: "#{counted} of #{past} past #{if past == 1, do: "huddl", else: "huddlz"} counted"
end
