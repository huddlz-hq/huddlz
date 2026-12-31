defmodule HuddlzWeb.Components.ListingCards do
  @moduledoc """
  How huddlz and groups are listed: as cards on Discover, a group's page and
  the Groups page, and beside their day in the calendar and the organizer's list.
  """
  use HuddlzWeb, :html

  import HuddlzWeb.Live.Helpers.HuddlCardHelpers

  attr :huddl, :map, required: true
  attr :label, :string, default: nil, doc: "the line above the title"
  attr :cover_id, :string, required: true
  attr :distance, :float, default: nil, doc: "miles from the place searched for"
  attr :rest, :global

  def huddl_card(assigns) do
    ~H"""
    <.card navigate={~p"/groups/#{@huddl.group.slug}/huddlz/#{@huddl.id}"} {@rest}>
      <:cover>
        <%= if @huddl.display_image_url do %>
          <.cover_image
            id={@cover_id}
            class="card-cover-img"
            image_url={@huddl.display_image_url}
          />
        <% else %>
          <.cover_fallback name={@huddl.group.name} />
        <% end %>
        <.date_stamp month={huddl_month(@huddl)} day={huddl_day(@huddl)} />
        <div class="card-tags">
          <.card_tag :if={@huddl.status == :in_progress} variant={:live}>Live now</.card_tag>
          <.card_tag :if={full?(@huddl)} variant={:full}>Full</.card_tag>
          <.card_tag variant={tag_variant(@huddl.event_type)}>
            {tag_label(@huddl.event_type)}
          </.card_tag>
        </div>
      </:cover>
      <:body>
        <span :if={@label} class="card-group">{@label}</span>
        <h3 class="card-title">{@huddl.title}</h3>
        <div class="card-meta">
          <span>{format_meta_when(@huddl)}</span>
          <%= if @distance do %>
            <span class="dot"></span>
            <span>{format_distance(@distance)}</span>
          <% end %>
          <%= if @huddl.rsvp_count > 0 || @huddl.max_attendees do %>
            <span class="dot"></span>
            <span>{rsvp_label(@huddl)}</span>
          <% end %>
        </div>
      </:body>
    </.card>
    """
  end

  attr :day, :map, required: true, doc: "`date`, `today?` and `other_month?`"
  attr :month, :string, required: true, doc: "how the month reads when the rail names it"

  @doc "The day a run of list rows falls on, drawn to their left."
  def day_rail(assigns) do
    ~H"""
    <div class="cal-agenda-rail">
      <span class="cal-agenda-weekday" aria-hidden="true">{Calendar.strftime(@day.date, "%a")}</span>
      <time
        datetime={Date.to_iso8601(@day.date)}
        class={["cal-agenda-daynum", @day.today? && "is-today"]}
        aria-label={Calendar.strftime(@day.date, "%A, %B %-d, %Y")}
      >
        {@day.date.day}
      </time>
      <span :if={@day.today?} class="cal-agenda-day-context">Today</span>
      <span :if={@day.other_month?} class="cal-agenda-day-context">
        {Calendar.strftime(@day.date, @month)}
      </span>
    </div>
    """
  end

  attr :group, :map, required: true
  attr :cover_id, :string, required: true
  attr :role, :atom, default: nil, doc: "the viewer's role, shown over the cover"

  def group_card(assigns) do
    ~H"""
    <.card navigate={~p"/groups/#{@group.slug}"}>
      <:cover>
        <.group_cover id={@cover_id} group={@group} />
        <div :if={@role} class="card-tags">
          <span class={["card-tag", @role != :member && to_string(@role)]}>
            {HuddlzWeb.GroupRole.label(@role)}
          </span>
        </div>
      </:cover>
      <:body>
        <span :if={@group.location} class="card-group">{@group.location}</span>
        <h2 class="card-title">{@group.name}</h2>
        <div :if={@group.member_count > 0} class="card-meta">
          <span>{member_count_label(@group.member_count)}</span>
        </div>
      </:body>
    </.card>
    """
  end

  def member_count_label(count), do: ngettext("1 member", "%{count} members", count)

  defp format_distance(miles) when miles < 1, do: "< 1 mi"

  defp format_distance(miles) when miles >= 100 do
    thousands = String.replace("#{round(miles)}", ~r/(?=\d{3}$)(?<=\d)/, ",")
    "#{thousands} mi"
  end

  defp format_distance(miles) do
    rounded = Float.round(miles * 1.0, 1)
    if rounded == trunc(rounded), do: "#{trunc(rounded)} mi", else: "#{rounded} mi"
  end
end
