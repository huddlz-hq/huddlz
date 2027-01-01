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
  alias HuddlzWeb.HuddlSchedule
  alias HuddlzWeb.Layouts

  # `:app` first: it reads the role as it stands once the page is listening,
  # so the admin gate decides on the current role, not the one just loaded.
  on_mount {HuddlzWeb.LiveUserAuth, :app}
  on_mount {HuddlzWeb.LiveUserAuth, :admin_required}

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, :page_title, "Admin")}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, socket |> assign(:period, Periods.parse_period(params["period"])) |> load()}
  end

  @impl true
  def handle_info({news, _id}, socket) when news in [:account_changed, :report_changed],
    do: {:noreply, load(socket)}

  defp load(%{assigns: %{period: period, current_user: user}} = socket) do
    assign(socket,
      stats: Admin.platform_overview!(period, actor: user),
      open_report_count: Accounts.count_account_reports!(false, actor: user)
    )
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
      <.page_head title="Overview">
        Account growth across huddlz, plus public groups and private groups you organize.
        <:actions>
          <.period_tabs
            periods={Periods.periods()}
            period={@period}
            path={&~p"/admin?period=#{&1}"}
          />
        </:actions>
      </.page_head>

      <div class="kpis platform" aria-describedby="overview-summary-scope">
        <div
          :for={figure <- figures(@stats, @period)}
          id={"kpi-#{figure.id}"}
          class="kpi"
        >
          <div class="label">{figure.label}</div>
          <output
            class={["value block", is_nil(figure.value) && "muted"]}
            aria-label={figure.label}
          >
            {figure.value || "—"}
          </output>
          <div class={["delta", figure.delta.tone]}>{figure.delta.text}</div>
          <.sparkline id={"spark-#{figure.id}"} points={figure.spark} />
        </div>
      </div>

      <p id="overview-summary-scope" class="mb-6 text-sm text-[var(--muted)]">
        People counts confirmed accounts; groups excludes archived groups. Both are current totals.
        Active people counts signed-in people who used huddlz on a day in the period.
        Days end at midnight UTC; today is included so far. Comparisons use complete preceding periods.
        <span :if={@period == "12m"}>12 months covers this month and the previous eleven.</span>
      </p>

      <p :if={@stats.people.estimated > 0} class="mb-4 text-sm text-[var(--muted)]">
        {estimated_signups(@stats.people.estimated)}
      </p>

      <div class="overview-row">
        <div id="held-panel" class="panel">
          <.panel_head title="Huddlz held" sub={held_sub(@stats.held.unit)}>
            <div class="stat">
              <span class="big">{@stats.held.count}</span>
              <span class="cmp">{period_delta(@stats.held, @period).text}</span>
            </div>
          </.panel_head>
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
          <.panel_head title="Turnout coverage" sub={coverage_sub(@stats.turnout)} />
          <p :if={@stats.turnout.past == 0} class="muted">
            No huddl ended in this period, so there was nothing to count.
          </p>
          <div :if={@stats.turnout.past > 0} class="coverage">
            <.breakdown parts={turnout_parts(@stats.turnout)} shares />
            <p class="coverage-note">The show rate is measured over the counted huddlz only.</p>
          </div>
        </div>
      </div>

      <div class="overview-row">
        <div id="active-groups-panel" class="panel">
          <.panel_head
            title="Most active groups"
            sub="By RSVPs for huddlz held in the period. Show rate is over the group's counted huddlz."
          >
            <span :if={@stats.active_groups.groups != []} class="panel-sub panel-count">
              {length(@stats.active_groups.groups)} of {@stats.active_groups.ranked}
            </span>
          </.panel_head>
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
                :for={group <- @stats.active_groups.groups}
                id={"active-group-#{group.id}"}
              >
                <td data-label="Group">
                  <.link navigate={~p"/groups/#{group.slug}"} class="group-name">
                    <span class="group-mark" aria-hidden="true">{group_initials(group.name)}</span>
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
          <.panel_head
            title="Coming up"
            sub={"The next #{@stats.coming_up.days} days across the platform"}
          >
            <.link navigate={~p"/discover"} class="pill">Discover</.link>
          </.panel_head>
          <p :if={@stats.coming_up.count == 0} class="muted">
            Nothing scheduled in the next {@stats.coming_up.days} days.
          </p>
          <div :if={@stats.coming_up.count > 0}>
            <div class="stat-row">
              <div id="coming-up-huddlz" class="stat">
                <output class="big" aria-label="Scheduled huddlz">{@stats.coming_up.count}</output>
                <span class="cmp">{ngettext("huddl", "huddlz", @stats.coming_up.count)} scheduled</span>
              </div>
              <div id="coming-up-rsvps" class="stat">
                <output class="big" aria-label="Upcoming RSVPs">{@stats.coming_up.rsvps}</output>
                <span class="cmp">RSVPs so far</span>
              </div>
              <div id="coming-up-groups" class="stat">
                <output class="big" aria-label="Upcoming groups">{@stats.coming_up.groups}</output>
                <span class="cmp">{ngettext("group", "groups", @stats.coming_up.groups)}</span>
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
        <.panel_head title="Drop-ins" sub={drop_ins_sub(@stats.drop_ins)} />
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
            <.breakdown parts={next_parts(@stats.drop_ins.next)} />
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
            <.breakdown
              :if={@stats.drop_ins.suggestions.emailed > 0}
              parts={suggestion_parts(@stats.drop_ins.suggestions)}
            />
          </div>
        </div>
        <p :if={@stats.drop_ins.rsvps > 0} class="coverage-note">
          What they did next is counted once per person per group, from their first RSVP of the period. Joining wins over RSVPing again.
        </p>
      </div>

      <div id="watch" class="panel">
        <.panel_head title="Neighborhood watch" sub={watch_sub(@stats.watch)} />
        <div class="watch-use">
          <div class="stat">
            <output class="big" aria-label="People who opened it">{@stats.watch.opened}</output>
            <span class="cmp">{watch_opened(@stats.watch, @period)}</span>
          </div>
          <div class="stat">
            <output class="big" aria-label="People watching now">{@stats.watch.people}</output>
            <span class="cmp">{watch_now(@stats.watch)}</span>
          </div>
          <div id="watch-next" class="coverage counts">
            <h3>{watch_next_title(@stats.watch.next)}</h3>
            <.breakdown
              :if={Enum.any?(Map.values(@stats.watch.next), &(&1 > 0))}
              parts={watch_next_parts(@stats.watch.next)}
            />
          </div>
        </div>
        <p class="coverage-note">
          What happened next is counted once per person per group. Joining wins over RSVPing. Groups someone stopped watching aren't counted.
        </p>
      </div>

      <div id="copies" class="panel">
        <.panel_head title="Copies" sub={copies_sub(@stats.copies)} />
        <p :if={@stats.copies.count == 0} class="muted">
          No huddlz were copied in this period.{compared_with_previous(@stats.copies, @period, " ")}
        </p>
        <div :if={@stats.copies.count > 0} class="copies-grid">
          <div class="stat">
            <output class="big" aria-label="Huddlz copied">{@stats.copies.count}</output>
            <span class="cmp">{copies_headline(@stats.copies, @period)}</span>
          </div>
          <div id="copies-sources" class="coverage counts">
            <h3>What they copied</h3>
            <.breakdown parts={copy_source_parts(@stats.copies)} />
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end

  attr :parts, :list,
    required: true,
    doc: "maps of `kind`, `label`, `count` and `spoken`, the label as the bar reads it out"

  attr :shares, :boolean, default: false, doc: "show each part's percentage beside its count"

  # A total split into its parts: one bar, then a row for each.
  defp breakdown(assigns) do
    ~H"""
    <div class="coverage-bar" role="img" aria-label={spoken(@parts)}>
      <span
        :for={part <- @parts}
        class={part.kind}
        style={"width: #{share(part.count, total(@parts))}%"}
      ></span>
    </div>
    <div class="coverage-rows">
      <.count_row
        :for={part <- @parts}
        kind={part.kind}
        label={part.label}
        count={part.count}
        of={@shares && total(@parts)}
      />
    </div>
    """
  end

  defp spoken(parts), do: Enum.map_join(parts, ", ", &"#{&1.count} #{&1.spoken}")

  defp total(parts), do: parts |> Enum.map(& &1.count) |> Enum.sum()

  attr :kind, :string, default: nil
  attr :label, :string, required: true
  attr :count, :integer, required: true
  attr :of, :any, default: nil

  # The Drop-ins and Copies panels show counts only, with no share beside them.
  defp count_row(assigns) do
    ~H"""
    <div class={["coverage-row", is_nil(@kind) && "plain"]}>
      <i :if={@kind} class={["sq", @kind]}></i>
      <span>{@label}</span>
      <output :if={!@of} aria-label={@label}>{@count}</output>
      <b :if={@of}>{@count}</b>
      <small :if={@of}>{share(@count, @of)}%</small>
    </div>
    """
  end

  defp share(_count, 0), do: 0
  defp share(count, of), do: round(count * 100 / of)

  defp turnout_parts(turnout) do
    [
      %{kind: "counted", label: "Counted", spoken: "counted", count: turnout.counted},
      %{
        kind: "skipped",
        label: "Skipped by the organizer",
        spoken: "skipped",
        count: turnout.skipped
      },
      %{
        kind: "unanswered",
        label: "Not answered",
        spoken: "not answered",
        count: turnout.unanswered
      }
    ]
  end

  defp coverage_sub(%{past: 0}), do: "What organizers did with the turnout prompt after a huddl"

  defp coverage_sub(%{past: past}) do
    "What organizers did with the turnout prompt after the " <>
      ngettext("1 huddl", "%{count} huddlz", past) <> " that ended."
  end

  # A no-break space keeps the date on one line inside the tile.
  defp measured_since(from) do
    format = if from.year == Date.utc_today().year, do: "%b\u00a0%-d", else: "%b\u00a0%-d, %Y"
    "Measured since #{Calendar.strftime(from, format)}"
  end

  defp measured_note(nil), do: ""
  defp measured_note(from), do: " #{measured_since(from)}."

  # ─── Copies ───────────────────────────────────────────────────────────

  # Unlike the other panels, Copies counts every group (ADR-0004), so the
  # subtitle says so before anyone compares it with them.
  defp copies_sub(%{measured_since: from}) do
    "Huddlz organizers made by copying another huddl. " <>
      "Across every group, private ones included. Counts, not rates." <> measured_note(from)
  end

  defp copies_headline(%{count: count, organizers: organizers, groups: groups} = copies, period) do
    ngettext("huddl", "huddlz", count) <>
      " copied by " <>
      ngettext("1 organizer", "%{count} organizers", organizers) <>
      " in " <> count_groups(groups) <> compared_with_previous(copies, period, " · ")
  end

  # The period before is compared only when the records cover all of it.
  defp compared_with_previous(%{previous: nil}, _period, _separator), do: ""

  defp compared_with_previous(%{previous: previous}, period, separator),
    do: "#{separator}#{previous} in the previous #{Periods.period_label(period)}"

  # Only copies made before source timing was recorded lack it, so that part
  # shows only while such copies fall in the period.
  defp copy_source_parts(copies) do
    [
      %{
        kind: "copied-past",
        label: "Copied from a past huddl",
        spoken: "copied from a past huddl",
        count: copies.past
      },
      %{
        kind: "copied-upcoming",
        label: "Copied from an upcoming huddl",
        spoken: "from an upcoming huddl",
        count: copies.upcoming
      }
    ] ++
      if copies.unknown > 0,
        do: [
          %{
            kind: "copy-unknown",
            label: "Source timing unavailable",
            spoken: "with source timing unavailable",
            count: copies.unknown
          }
        ],
        else: []
  end

  # ─── Neighborhood watch ───────────────────────────────────────────────

  defp watch_sub(%{measured_since: from}) do
    "People keeping an eye on groups they haven't joined. Counts only, never who watches what." <>
      measured_note(from)
  end

  defp watch_opened(%{opened: opened} = watch, period) do
    ngettext("person", "people", opened) <>
      " opened it" <> compared_with_previous(watch, period, " · ")
  end

  defp watch_now(%{people: people, groups: groups}),
    do:
      ngettext("person is", "people are", people) <>
        " watching " <> count_groups(groups) <> " now"

  defp watch_next_title(next) do
    case next |> Map.values() |> Enum.sum() do
      0 -> "Nobody started watching a group in this period"
      1 -> "What happened after the 1 new watch"
      begun -> "What happened after the #{begun} new watches"
    end
  end

  defp watch_next_parts(next) do
    [
      %{
        kind: "joined",
        label: "Joined the group",
        spoken: "joined the group",
        count: next.joined
      },
      %{
        kind: "rsvped-again",
        label: "RSVPd without joining",
        spoken: "RSVPd without joining",
        count: next.rsvped
      },
      %{kind: "nothing", label: "Still watching", spoken: "still watching", count: next.watching}
    ]
  end

  # ─── Drop-ins ─────────────────────────────────────────────────────────

  defp drop_ins_sub(%{measured_since: from}) do
    "People who RSVPd to a huddl of a group they hadn't joined. Counts, not rates." <>
      measured_note(from)
  end

  defp drop_ins_headline(%{rsvps: rsvps, total_rsvps: total, people: people, groups: groups}) do
    "of " <>
      ngettext("1 RSVP", "%{count} RSVPs", total) <>
      " " <>
      ngettext(
        "came from a person who wasn't a member of the group",
        "came from people who weren't members of the group",
        rsvps
      ) <>
      " · " <>
      ngettext("1 person", "%{count} people", people) <> " across " <> count_groups(groups)
  end

  defp next_parts(next) do
    [
      %{
        kind: "joined",
        label: "Joined the group",
        spoken: "joined the group",
        count: next.joined
      },
      %{
        kind: "rsvped-again",
        label: "RSVPd again without joining",
        spoken: "RSVPd again without joining",
        count: next.rsvped_again
      },
      %{
        kind: "nothing",
        label: "Haven't RSVPd again",
        spoken: "haven't RSVPd again",
        count: next.nothing
      }
    ]
  end

  defp join_sources_title(joined),
    do: ngettext("Where the 1 join came from", "Where the %{count} joins came from", joined)

  # Most joins first; joins with no recorded source stay last.
  defp ranked_sources(sources) do
    {recorded, unrecorded} = Enum.split_with(sources, & &1.source)
    Enum.sort_by(recorded, &(-&1.count)) ++ unrecorded
  end

  defp join_source_label(:huddl_page), do: "The huddl page"
  defp join_source_label(:groups_page), do: "The groups page"
  defp join_source_label(:watch_page), do: "The Watch page"
  defp join_source_label(:group_page), do: "The group page"
  defp join_source_label(:join_suggestion_email), do: "The join suggestion email"

  defp join_source_label(:join_suggestion_notification),
    do: "The join suggestion in notifications"

  defp join_source_label(:rsvp_confirmation_email), do: "The RSVP confirmation email"
  defp join_source_label(nil), do: "No recorded source"

  defp suggestions_title(0), do: "No suggestions to join were emailed"

  defp suggestions_title(emailed),
    do:
      ngettext(
        "1 suggestion to join was emailed",
        "%{count} suggestions to join were emailed",
        emailed
      )

  defp suggestion_parts(suggestions) do
    [
      %{kind: "joined", label: "Joined since", spoken: "joined since", count: suggestions.joined},
      %{
        kind: "dismissed",
        label: "Chose Not now",
        spoken: "chose Not now",
        count: suggestions.dismissed
      },
      %{
        kind: "turned-off",
        label: "Turned the email off",
        spoken: "turned the email off",
        count: suggestions.turned_off
      },
      %{kind: "nothing", label: "Nothing yet", spoken: "nothing yet", count: suggestions.nothing}
    ]
  end

  defp quiet?(%{count: 0, cancelled: 0}), do: true
  defp quiet?(_held), do: false

  defp held_sub(unit),
    do: "Published huddlz that ended in each #{unit}. Dashed means cancelled."

  defp quiet_groups_line(%{quiet: quiet, never_held: never}, period) do
    "#{count_groups(quiet)} held nothing in these #{Periods.period_label(period)}#{never_held(never)}."
  end

  defp never_held(0), do: ""

  defp never_held(n),
    do:
      "; " <>
        ngettext(
          "1 of them has never held a huddl",
          "%{count} of them have never held a huddl",
          n
        )

  defp count_groups(n), do: ngettext("1 group", "%{count} groups", n)

  defp signups_figure(%{capacity: nil, rsvp_count: count}), do: "#{count}"
  defp signups_figure(%{capacity: capacity, rsvp_count: count}), do: "#{count} / #{capacity}"

  defp estimated_signups(n) do
    ngettext(
      "1 account has an estimated sign-up date, excluded from growth.",
      "%{count} accounts have estimated sign-up dates, excluded from growth.",
      n
    )
  end

  # ─── Figures ──────────────────────────────────────────────────────────

  # The tiles along the top. A `value` of nil means there is no figure yet.
  defp figures(stats, period) do
    %{people: people, active: active, groups: groups, held: held, rsvps: rsvps, turnout: turnout} =
      stats

    [
      %{
        id: "people",
        label: "People",
        value: people.count,
        delta: people_delta(people, period),
        spark: people.spark
      },
      %{
        id: "active",
        label: "Active people",
        value: if(active.measured_from, do: active.count),
        delta: active_delta(active, period),
        spark: active.spark
      },
      %{
        id: "groups",
        label: "Groups",
        value: groups.count,
        delta: groups_delta(groups),
        spark: groups.spark
      },
      %{
        id: "huddlz",
        label: "Huddlz held",
        value: held.count,
        delta: period_delta(held, period),
        spark: held.spark
      },
      %{
        id: "rsvps",
        label: "RSVPs",
        value: rsvps.count,
        delta: period_delta(rsvps, period),
        spark: rsvps.spark
      },
      %{
        id: "showrate",
        label: "Show rate",
        value: if(turnout.counted > 0, do: show_rate_value(turnout)),
        delta: show_rate_delta(turnout),
        spark: turnout.spark
      }
    ]
  end

  # What changed reads as a sentence; a zero is muted, never a warning.
  defp people_delta(%{joined: 0}, period),
    do: %{tone: "muted", text: "No recorded sign-ups in #{Periods.period_label(period)}"}

  defp people_delta(%{joined: n}, period),
    do: %{tone: nil, text: "+#{n} recorded in #{Periods.period_label(period)}"}

  # Active people compares only against a fully measured previous period;
  # before that the line says when measuring began.
  defp active_delta(%{measured_from: nil}, _period),
    do: %{tone: "muted", text: "Not measured yet"}

  defp active_delta(%{count: 0, previous: nil}, _period), do: %{tone: "muted", text: "No one yet"}

  defp active_delta(%{previous: nil, measured_from: from}, _period),
    do: %{tone: "muted", text: measured_since(from)}

  defp active_delta(%{count: 0}, _period), do: %{tone: "muted", text: "No one in this period"}
  defp active_delta(active, period), do: period_delta(active, period)

  defp period_delta(%{count: 0}, _period), do: %{tone: "muted", text: "Nothing in this period"}

  defp period_delta(%{previous: 0}, period),
    do: %{tone: "muted", text: "None in the previous #{Periods.period_label(period)}"}

  defp period_delta(%{count: count, previous: previous}, period) do
    change = round((count - previous) * 100 / previous)
    sign = if change < 0, do: "−", else: "+"

    %{
      tone: if(count < previous, do: "muted"),
      text: "#{sign}#{abs(change)}% vs previous #{Periods.period_label(period)}"
    }
  end

  defp groups_delta(%{started: 0, held: 0}), do: %{tone: "muted", text: "Nothing in this period"}

  defp groups_delta(%{started: started, held: held}),
    do: %{tone: nil, text: "+#{started} started · #{held} held a huddl"}

  defp show_rate_delta(%{counted: 0}), do: %{tone: "muted", text: "No turnout recorded yet"}

  defp show_rate_delta(%{counted: counted, past: past}) do
    past_huddlz = ngettext("1 past huddl", "%{count} past huddlz", past)
    %{tone: nil, text: "#{counted} of #{past_huddlz} counted"}
  end

  defp show_rate_value(%{show_rate: nil}), do: "—"
  defp show_rate_value(%{show_rate: rate}), do: "#{rate}%"
end
