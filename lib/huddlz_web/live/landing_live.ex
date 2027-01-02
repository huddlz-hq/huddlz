defmodule HuddlzWeb.LandingLive do
  @moduledoc """
  Landing page at `/`: one question, a search box, and a crowd of people who
  act out what is typed into it (`assets/js/plaza`).

  The page answers while the visitor types: how many huddlz match, near the
  place they picked. Searching opens Discover, where the crowd's last act is to
  bring in the results. Everything here works without the crowd, which needs
  a graphics card and stands still for people who want no motion.

  Authenticated users are redirected to their agenda.
  """
  use HuddlzWeb, :live_view

  alias Huddlz.Communities
  alias Huddlz.TimeZone
  alias HuddlzWeb.AuthReturnTo
  alias HuddlzWeb.HuddlSchedule

  on_mount {HuddlzWeb.LiveUserAuth, :redirect_to_me_if_authenticated}

  # "Near" means what it means on Discover before anyone moves its slider.
  @near_miles 25

  # The crowd acts out at most this many different huddlz.
  @stage_size 40

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "huddlz")
     |> assign(:body_class, "is-landing")
     |> assign(:location, nil)
     |> assign(:waiting_query, nil)
     |> assign_query("")}
  end

  @impl true
  def handle_event("look", %{"search" => %{"q" => query}}, socket) do
    {:noreply, assign_query(socket, query)}
  end

  # A place picked in Near shows at once but its coordinates arrive later.
  # A search submitted in between waits for them, so Discover always opens
  # with the place the visitor sees.
  def handle_event(
        "search",
        %{"search" => %{"q" => query}},
        %{assigns: %{location: :pending}} = socket
      ) do
    {:noreply, socket |> assign_query(query) |> assign(:waiting_query, query)}
  end

  def handle_event("search", %{"search" => %{"q" => query}}, socket) do
    {:noreply, open_discover(socket, query)}
  end

  # The crowd asks who is meeting nearby once it is ready to act them out.
  def handle_event("cast", _params, socket) do
    {:reply, %{huddlz: cast(socket.assigns.location)}, socket}
  end

  @impl true
  def handle_info({:location_pending, "location-autocomplete"}, socket) do
    {:noreply, assign(socket, :location, :pending)}
  end

  # Every pick here passes through :pending first, so a place that arrives
  # at any other time belongs to a pick that was since cleared.
  def handle_info(
        {:location_selected, "location-autocomplete", location},
        %{assigns: %{location: :pending}} = socket
      ) do
    socket = assign(socket, :location, location)

    case socket.assigns.waiting_query do
      nil ->
        {:noreply, socket |> recount() |> push_event("plaza:place", %{name: place(location)})}

      query ->
        {:noreply, open_discover(socket, query)}
    end
  end

  def handle_info({:location_selected, "location-autocomplete", _stale}, socket),
    do: {:noreply, socket}

  def handle_info({:location_cleared, "location-autocomplete"}, socket) do
    {:noreply,
     socket
     |> assign(location: nil, waiting_query: nil)
     |> recount()
     |> push_event("plaza:place", %{name: nil})}
  end

  defp assign_query(socket, query) do
    socket
    |> assign(:search, to_form(%{"q" => query}, as: :search))
    |> assign(:query, String.trim(query))
    |> recount()
  end

  defp recount(%{assigns: %{query: ""}} = socket), do: assign(socket, :found, nil)

  defp recount(%{assigns: %{query: query, location: location}} = socket),
    do: assign(socket, :found, find(words(query), location))

  defp open_discover(socket, query) do
    words = words(query)

    push_navigate(socket,
      to: discover_path(words, socket.assigns.location, find(words, socket.assigns.location))
    )
  end

  # "Anything" asks for every huddl rather than for a kind of huddl.
  defp words(query) do
    query = String.trim(query)

    if query =~ ~r/\A(?:(?:huddlz?|huddles?|anything|everything|all)\b\W*)+\z/iu,
      do: "",
      else: query
  end

  # How many upcoming huddlz match: `here` to meet up in person, `online` to
  # join from anywhere, and `farther` than the visitor's place reaches.
  # Without a place, everything is here. A search that fails is no answer,
  # which is not the same as nobody having started it.
  defp find(words, %{latitude: _, longitude: _} = location) do
    with {:ok, %{count: online}} <- count(words, location, nil, :virtual),
         {:ok, %{count: near}} <- count(words, location, @near_miles, nil),
         {:ok, %{count: all}} <- count(words, location, nil, nil) do
      %{here: near - online, online: online, farther: all - near}
    else
      {:error, _reason} -> nil
    end
  end

  defp find(words, _no_place) do
    case count(words, nil, nil, nil) do
      {:ok, %{count: count}} -> %{here: count, online: 0, farther: 0}
      {:error, _reason} -> nil
    end
  end

  defp count(words, location, miles, type),
    do: search(words, location, miles, type, page: [limit: 1, count: true])

  # The people in the plaza stand for real huddlz: the next ones to meet in
  # person near the visitor, one for each title so a weekly series is one.
  defp cast(location) do
    miles = if is_map(location), do: @near_miles
    options = [page: [limit: @stage_size], load: [:rsvp_count, :group]]

    case search("", location, miles, nil, options) do
      {:ok, %{results: huddlz}} ->
        huddlz
        |> Enum.reject(&(&1.event_type == :virtual))
        |> Enum.uniq_by(& &1.title)
        |> Enum.map(&part/1)

      {:error, _reason} ->
        []
    end
  end

  defp part(huddl) do
    %{
      title: huddl.title,
      group: to_string(huddl.group.name),
      going: huddl.rsvp_count,
      when: meets_at(huddl),
      near: home_city(huddl),
      path: ~p"/groups/#{huddl.group.slug}/huddlz/#{huddl.id}"
    }
  end

  # A huddl's own address is whatever its organizer wrote, so its sign goes by
  # its group's city, for as long as the huddl meets near there.
  defp home_city(%{latitude: lat, longitude: lng, group: group})
       when is_float(lat) and is_float(lng) do
    if miles_apart({lat, lng}, {group.latitude, group.longitude}) <= @near_miles,
      do: place(%{display_text: group.location})
  end

  defp home_city(_no_position), do: nil

  # On a flat map, which is close enough at the distances that count as near.
  defp miles_apart({lat, lng}, {other_lat, other_lng}) do
    east = (lng - other_lng) * :math.cos(lat * :math.pi() / 180)
    69 * :math.sqrt((lat - other_lat) ** 2 + east ** 2)
  end

  # Short enough for a sign: the weekday when that says which day it is.
  defp meets_at(huddl) do
    local = HuddlSchedule.local_starts_at(huddl)
    today = DateTime.to_date(DateTime.now!(huddl.time_zone))
    soon? = Date.diff(DateTime.to_date(local), today) < 7

    Calendar.strftime(local, if(soon?, do: "%a %-I:%M %p", else: "%b %-d, %-I:%M %p"))
  end

  defp search(words, location, miles, type, opts) do
    {latitude, longitude, time_zone} = coordinates(location)

    Communities.search_huddlz(
      words,
      :upcoming,
      type,
      latitude,
      longitude,
      miles,
      nil,
      %{search_time_zone: time_zone},
      [query: [filter: [has_readable_group: true], sort: [starts_at: :asc]]] ++ opts
    )
  end

  defp coordinates(%{latitude: latitude, longitude: longitude, time_zone: time_zone}),
    do: {latitude, longitude, time_zone}

  defp coordinates(_no_place), do: {nil, nil, TimeZone.canonical_or_eastern(nil)}

  # When everything that matches is out of reach, Discover opens on it.
  defp discover_path(words, location, found \\ nil) do
    params =
      [{"q", words} | location_params(location)]
      |> Kernel.++(if farther?(found), do: [{"distance", "any"}, {"sort", "nearest"}], else: [])
      |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)

    case params do
      [] -> ~p"/discover"
      params -> ~p"/discover?#{params}"
    end
  end

  defp location_params(%{display_text: text, latitude: lat, longitude: lng, time_zone: zone}) do
    [
      {"location", text},
      {"lat", Float.to_string(lat)},
      {"lng", Float.to_string(lng)},
      {"time_zone", zone}
    ]
  end

  defp location_params(_no_place), do: []

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.skip_link />
    <Layouts.flash_group flash={@flash} />

    <div
      id="plaza"
      class="plaza"
      phx-hook="Plaza"
      data-word={@query}
      data-answer={answer(@found)}
    >
      <header class="plaza-bar">
        <span class="plaza-mark">huddlz</span>
        <div class="plaza-account">
          <.link navigate={~p"/sign-in"} class="plaza-button is-quiet">Sign in</.link>
          <.link navigate={~p"/register"} class="plaza-button" data-plaza-cheer>Join huddlz</.link>
        </div>
      </header>

      <main id="main-content" class="plaza-say" tabindex="-1">
        <h1 aria-live="polite">{headline(@query, @found, @location)}</h1>
        <%!-- The crowd shows what a huddl is; this says it where there's no crowd. --%>
        <p class="plaza-about">
          A huddl is people nearby getting together to do something they like.
          Find one, or start your own.
        </p>

        <div class={["plaza-find", farther?(@found) && "is-roomy"]} role="search">
          <.form
            for={@search}
            id="landing-search"
            class="plaza-into"
            phx-change="look"
            phx-submit="search"
          >
            <.input
              field={@search[:q]}
              type="search"
              aria-label="What are you into?"
              placeholder="Type anything"
              phx-debounce="500"
              maxlength="80"
              autocomplete="off"
              autocapitalize="off"
              spellcheck="false"
              enterkeyhint="search"
            />
          </.form>
          <div class="plaza-near">
            <.live_component
              module={HuddlzWeb.Live.LocationAutocomplete}
              id="location-autocomplete"
              variant={:filter_pill}
              placeholder="Anywhere"
              notify_pending
            />
          </div>
          <button type="submit" form="landing-search" class="plaza-button">
            {find_label(@found)}
          </button>
        </div>

        <p class={["plaza-more", nobody?(@found) && "is-invitation"]}>
          <.link :if={here?(@found)} navigate={discover_path("", @location)}>
            {if is_map(@location), do: "Browse everything nearby", else: "Browse everything"}
          </.link>
          <.link
            :if={!here?(@found)}
            navigate={AuthReturnTo.path(~p"/register", ~p"/groups/new")}
          >
            Start the first one
          </.link>
          <.link :if={is_nil(@found)} navigate={~p"/outside"}>Walk around outside</.link>
        </p>
      </main>

      <div id="plaza-stage" class="plaza-stage" phx-update="ignore">
        <div data-signs></div>
        <span class="plaza-you" data-you aria-hidden="true" hidden>You</span>
        <section class="plaza-card" data-card aria-live="polite" hidden>
          <h2 data-title></h2>
          <p data-when></p>
          <p data-going></p>
          <div class="plaza-card-actions">
            <%!-- The crowd fills in where this goes, once a circle is picked. --%>
            <a
              class="plaza-button"
              data-link
              data-plaza-cheer
              data-phx-link="redirect"
              data-phx-link-state="push"
            >
              See this huddl
            </a>
            <button type="button" class="plaza-button is-plain" data-back>Back to the plaza</button>
          </div>
        </section>
        <button type="button" class="plaza-pause" data-pause hidden>Pause</button>
      </div>
    </div>
    """
  end

  # Whether there is anything for the crowd to be excited about.
  defp answer(nil), do: nil
  defp answer(found), do: if(nobody?(found), do: "none", else: "some")

  defp headline(_query, nil, _location), do: "What are you into?"

  defp headline(query, %{here: 0, online: 0, farther: 0}, _location),
    do: "Nobody’s started “#{query}” yet."

  defp headline(query, %{here: 0, online: 0}, location),
    do: "Nothing#{about(query)}#{near(location)} yet"

  defp headline(query, %{here: 0, online: online}, location),
    do: "Nothing#{about(query)}#{near(location)} yet, but #{online} online"

  defp headline(query, %{here: here, online: 0}, location),
    do: "#{huddlz(here)}#{about(query)}#{near(location)}"

  defp headline(query, %{here: here, online: online}, location),
    do: "#{huddlz(here)}#{about(query)}#{near(location)}, plus #{online} online"

  defp about(query), do: if(words(query) == "", do: "", else: " for “#{query}”")

  defp near(location) when is_map(location), do: " near #{place(location)}"
  defp near(_no_place), do: ""

  defp huddlz(1), do: "1 huddl"
  defp huddlz(count), do: "#{count} huddlz"

  defp find_label(nil), do: "Find huddlz"
  defp find_label(%{here: 0, online: 0, farther: 0}), do: "Find huddlz"
  defp find_label(%{here: 0, online: 0, farther: farther}), do: "Show #{farther} farther away"
  defp find_label(%{here: here, online: online}), do: "Show #{huddlz(here + online)}"

  defp here?(nil), do: true
  defp here?(%{here: here}), do: here > 0

  # Everything that matches is out of the place's reach.
  defp farther?(%{here: 0, online: 0, farther: farther}), do: farther > 0
  defp farther?(_found), do: false

  defp nobody?(%{here: 0, online: 0, farther: 0}), do: true
  defp nobody?(_found), do: false

  defp place(%{main_text: name}) when is_binary(name) and name != "", do: name
  defp place(%{display_text: text}), do: text |> String.split(",") |> hd()
end
