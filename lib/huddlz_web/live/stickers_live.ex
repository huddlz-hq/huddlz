defmodule HuddlzWeb.StickersLive do
  @moduledoc """
  LiveView at `/stickers`: the stickers the signed-in person has earned, and the
  next one of each kind with how far along they are. Opening it hands over
  whatever they've earned since the last daily round.
  """
  use HuddlzWeb, :live_view

  import HuddlzWeb.Components.Sticker

  alias Huddlz.Accounts
  alias Huddlz.Accounts.Stickers
  alias Huddlz.Accounts.Stickers.Words
  alias Huddlz.TimeZone
  alias HuddlzWeb.Layouts

  on_mount {HuddlzWeb.LiveUserAuth, :live_user_required}
  on_mount {HuddlzWeb.LiveUserAuth, :app}

  @shelves [
    {"How long you've been here", [:class, :years]},
    {"Your huddlz", [:huddlz]},
    {"Year by year", [:huddlz_in_year]},
    {"Groups", [:groups]},
    {"Organizing", [:started, :organized, :full_house]}
  ]
  @surprises [:one_day, :one_group, :first_in, :off_the_bench, :cities, :online]

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user
    zone = TimeZone.canonical_or_eastern(user.home_time_zone)
    moments = Stickers.moments(user)
    Stickers.award(user, moments)
    stickers = Accounts.list_stickers!(actor: user)

    {:ok,
     socket
     |> assign(:page_title, "Stickers")
     |> assign(:count, length(stickers))
     |> assign(:zone, zone)
     |> assign(:shelves, Enum.map(@shelves, &shelf(&1, stickers, moments, zone)))
     |> assign(:surprises, earned(stickers, @surprises))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      unread_notification_count={@unread_notification_count}
      sidebar_owned_groups={@sidebar_owned_groups}
      active="stickers"
    >
      <.page_head title="Stickers">
        You have {@count} so far. Go to huddlz, join groups and organize to get more.
        A huddl counts once it's over, if you RSVPd.
      </.page_head>

      <div id="stickers">
        <section :for={shelf <- @shelves} class="panel">
          <.panel_head title={shelf.title} />
          <ul class="sticker-shelf">
            <.still_to_come
              :for={next <- shelf.next}
              next={next}
              joined_at={@current_user.inserted_at}
              zone={@zone}
            />
            <.earned_sticker :for={sticker <- shelf.earned} sticker={sticker} zone={@zone} />
          </ul>
        </section>

        <section class="panel">
          <.panel_head title="Surprises" />
          <ul class="sticker-shelf">
            <.earned_sticker :for={sticker <- @surprises} sticker={sticker} zone={@zone} />
            <li class="sticker-tile">
              <.mystery_sticker />
              <h3>{if @surprises == [], do: "There are some", else: "There are more"}</h3>
              <p>You find out when you get one.</p>
            </li>
          </ul>
        </section>
      </div>
    </Layouts.app>
    """
  end

  attr :sticker, :map, required: true
  attr :zone, :string, required: true

  defp earned_sticker(assigns) do
    ~H"""
    <li class="sticker-tile" data-earned>
      <.sticker sticker={@sticker} />
      <h3>{Words.name(@sticker)}</h3>
      <p>{Words.line(@sticker)}</p>
      <p class="sticker-date">{date(@sticker.earned_at, @zone)}</p>
    </li>
    """
  end

  attr :next, :map, required: true
  attr :joined_at, DateTime, required: true
  attr :zone, :string, required: true

  defp still_to_come(assigns) do
    ~H"""
    <li class="sticker-tile">
      <.sticker sticker={@next} locked />
      <h3>{Words.name(@next)}</h3>
      <p>{goal(@next, @joined_at, @zone)}</p>
      <div :if={@next.measure != :years and @next.number > 1} class="sticker-progress">
        <span style={"width: #{100 * @next.count / @next.number}%"}></span>
      </div>
    </li>
    """
  end

  defp shelf({title, measures}, stickers, moments, zone) do
    next =
      for measure <- measures -- [:class],
          next = Stickers.next(measure, current_year(measure, zone), moments, stickers),
          do: next

    %{title: title, next: next, earned: earned(stickers, measures)}
  end

  defp current_year(:huddlz_in_year, zone), do: DateTime.now!(zone).year
  defp current_year(_measure, _zone), do: nil

  # The furthest along first.
  defp earned(stickers, measures) do
    for measure <- measures,
        sticker <- Enum.sort_by(stickers, &{&1.year, &1.number}, :desc),
        sticker.measure == measure,
        do: sticker
  end

  defp goal(%{measure: :years, number: number}, joined_at, zone),
    do: "Yours on #{joined_at |> DateTime.shift(year: number) |> date(zone)}."

  defp goal(%{measure: :started, number: 1}, _, _), do: "Start a group."
  defp goal(%{measure: :full_house, number: 1}, _, _), do: "Fill up a huddl you organize."
  defp goal(%{measure: :organized, number: 1}, _, _), do: "Organize a huddl."

  defp goal(%{measure: measure, number: number, count: count}, _, _),
    do: "#{Words.count(count)} of #{Words.count(number)} #{thing(measure, number)}"

  defp thing(measure, 1) when measure in [:huddlz, :huddlz_in_year], do: "huddl"
  defp thing(measure, _) when measure in [:huddlz, :huddlz_in_year], do: "huddlz"
  defp thing(:groups, number), do: ngettext("group", "groups", number)
  defp thing(:started, _), do: "groups started"
  defp thing(:organized, _), do: "organized"
  defp thing(:full_house, _), do: "filled up"

  defp date(at, zone),
    do: at |> DateTime.shift_zone!(zone) |> Calendar.strftime("%b %-d, %Y")
end
