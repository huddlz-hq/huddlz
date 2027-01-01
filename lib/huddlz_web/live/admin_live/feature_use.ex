defmodule HuddlzWeb.AdminLive.FeatureUse do
  @moduledoc """
  The "Feature use" card of the admin overview: a row per feature saying how
  much it is used, opening to what came of it and how that is counted.

  Counts only, never rates and never names.
  """
  use HuddlzWeb, :html

  alias Huddlz.Communities.Periods

  attr :stats, :map, required: true
  attr :period, :string, required: true

  def feature_use(%{stats: stats} = assigns) do
    assigns =
      assign(assigns,
        watch: stats.watch,
        drop_ins: stats.drop_ins,
        suggestions: stats.drop_ins.suggestions,
        copies: stats.copies,
        new_watches: stats.watch.next |> Map.values() |> Enum.sum(),
        before: "in the #{Periods.period_label(assigns.period)} before"
      )

    ~H"""
    <div id="feature-use" class="panel">
      <.panel_head title="Feature use" />

      <.feature id="watch" icon="hero-home" title="Neighborhood watch" since={@watch.measured_since}>
        <:summary>
          <output aria-label="People who opened it">{@watch.opened}</output>
          {ngettext("person", "people", @watch.opened)} opened it · <b>{@new_watches}</b>
          {ngettext("new watch", "new watches", @new_watches)}
        </:summary>
        <p>
          <output aria-label="People watching now">{@watch.people}</output>
          {ngettext("person is", "people are", @watch.people)} watching {groups(@watch.groups)} now.
          <span :if={@watch.previous}>{people(@watch.previous)} opened it {@before}.</span>
        </p>
        <p :if={@new_watches == 0}>Nobody started watching a group in this period.</p>
        <.counts
          :if={@new_watches > 0}
          title={ngettext("After the 1 new watch", "After the %{count} new watches", @new_watches)}
          rows={[
            {"Joined the group", @watch.next.joined},
            {"RSVPd without joining", @watch.next.rsvped},
            {"Still watching", @watch.next.watching}
          ]}
        />
        <p>
          Each person counts once per group, and joining wins over an RSVP. Groups someone stopped watching aren't counted. Who watches what stays private.
        </p>
      </.feature>

      <.feature id="drop-ins" icon="hero-user-plus" title="Drop-ins" since={@drop_ins.measured_since}>
        <:summary>
          <span :if={@drop_ins.rsvps == 0}>No RSVPs from people who hadn't joined the group</span>
          <span :if={@drop_ins.rsvps > 0}>
            <b>{@drop_ins.people}</b> {ngettext("person", "people", @drop_ins.people)} ·
            <b>{@drop_ins.rsvps}</b>
            {ngettext("RSVP", "RSVPs", @drop_ins.rsvps)} across
            <b>{@drop_ins.groups}</b> {ngettext("group", "groups", @drop_ins.groups)}
          </span>
        </:summary>
        <p>
          People who hadn't joined the group made {@drop_ins.rsvps} of {ngettext(
            "1 RSVP",
            "%{count} RSVPs",
            @drop_ins.total_rsvps
          )}.
        </p>
        <.counts
          :if={@drop_ins.rsvps > 0}
          title="What they did next"
          rows={[
            {"Joined the group", @drop_ins.next.joined},
            {"RSVPd again without joining", @drop_ins.next.rsvped_again},
            {"Haven't RSVPd again", @drop_ins.next.nothing}
          ]}
        />
        <.counts
          :if={@drop_ins.next.joined > 0}
          title={
            ngettext(
              "Where the 1 join came from",
              "Where the %{count} joins came from",
              @drop_ins.next.joined
            )
          }
          rows={join_sources(@drop_ins.join_sources)}
        />
        <p>
          Each person counts once per group, from their first RSVP of the period, and joining wins over another RSVP.
        </p>
      </.feature>

      <.feature id="suggestions" icon="hero-envelope" title="Suggestions to join">
        <:summary>
          <span :if={@suggestions.emailed == 0}>No emails sent</span>
          <span :if={@suggestions.emailed > 0}>
            <b>{@suggestions.emailed}</b>
            {ngettext("email", "emails", @suggestions.emailed)} sent · <b>{@suggestions.joined}</b>
            joined afterward
          </span>
        </:summary>
        <p>A drop-in gets one email per group, a day after the huddl.</p>
        <.counts
          :if={@suggestions.emailed > 0}
          title={ngettext("After the 1 email", "After the %{count} emails", @suggestions.emailed)}
          rows={[
            {"Joined the group", @suggestions.joined},
            {"Chose “Not now”", @suggestions.dismissed},
            {"Email is off now", @suggestions.turned_off},
            {"Nothing yet", @suggestions.nothing}
          ]}
        />
        <p>A later join counts here even if it happened on another page.</p>
      </.feature>

      <.feature
        id="copies"
        icon="hero-document-duplicate"
        title="Copies"
        since={@copies.measured_since}
      >
        <:summary>
          <span :if={@copies.count == 0}>No huddlz were copied</span>
          <span :if={@copies.count > 0}>
            <b>{@copies.organizers}</b>
            {ngettext("organizer", "organizers", @copies.organizers)} made <b>{@copies.count}</b>
            {ngettext("copy", "copies", @copies.count)} in
            <b>{@copies.groups}</b> {ngettext("group", "groups", @copies.groups)}
          </span>
        </:summary>
        <p>
          <output aria-label="Huddlz copied">{@copies.count}</output>
          {ngettext("huddl", "huddlz", @copies.count)} started as a copy{if @copies.previous,
            do: ", #{@copies.previous} #{@before}"}.
        </p>
        <.counts
          :if={@copies.count > 0}
          title="What they copied"
          rows={[
            {"A past huddl", @copies.past},
            {"An upcoming huddl", @copies.upcoming}
            | if(@copies.unknown > 0, do: [{"Source timing unavailable", @copies.unknown}], else: [])
          ]}
        />
        <p>This counts every group, private ones included.</p>
      </.feature>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :icon, :string, required: true
  attr :title, :string, required: true
  attr :since, Date, default: nil, doc: "the first day measured, when the period began before it"
  slot :summary, required: true
  slot :inner_block, required: true

  defp feature(assigns) do
    ~H"""
    <details id={@id} phx-mounted={JS.ignore_attributes("open")}>
      <summary>
        <i><.icon name={@icon} class="size-5" /></i>
        <span>
          {@title}
          <small>
            {render_slot(@summary)}<br :if={@since} />{@since &&
              "Measured since #{short_date(@since)}"}
          </small>
        </span>
        <.icon name="hero-chevron-down" class="size-4" />
      </summary>
      <div class="fold">{render_slot(@inner_block)}</div>
    </details>
    """
  end

  attr :title, :string, required: true
  attr :rows, :list, required: true, doc: "`{label, count}`"

  @doc "Counts that add up to what the title says, one line each."
  def counts(assigns) do
    ~H"""
    <h3>{@title}</h3>
    <dl>
      <div :for={{label, count} <- @rows}>
        <dt>{label}</dt>
        <dd><output aria-label={label}>{count}</output></dd>
      </div>
    </dl>
    """
  end

  @doc "A day within the last twelve months. A no-break space keeps it on one line."
  def short_date(day), do: Calendar.strftime(day, "%b\u00a0%-d")

  defp groups(count), do: ngettext("1 group", "%{count} groups", count)
  defp people(count), do: ngettext("1 person", "%{count} people", count)

  # Most joins first; joins with no recorded source stay last.
  defp join_sources(sources) do
    {recorded, unrecorded} = Enum.split_with(sources, & &1.source)

    for %{source: source, count: count} when count > 0 <-
          Enum.sort_by(recorded, & &1.count, :desc) ++ unrecorded,
        do: {join_source(source), count}
  end

  defp join_source(:huddl_page), do: "The huddl page"
  defp join_source(:groups_page), do: "The groups page"
  defp join_source(:watch_page), do: "The Watch page"
  defp join_source(:group_page), do: "The group page"
  defp join_source(:join_suggestion_email), do: "The join suggestion email"
  defp join_source(:join_suggestion_notification), do: "The join suggestion in notifications"
  defp join_source(:rsvp_confirmation_email), do: "The RSVP confirmation email"
  defp join_source(nil), do: "No recorded source"
end
