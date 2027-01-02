defmodule HuddlzWeb.OutsideLive do
  @moduledoc """
  Outside at `/outside`: paper models of real neighborhoods that take on color
  where huddlz have met (`assets/js/outside`).

  This is an experiment. It shows only what anyone can open, one area at a
  time, and asks people what they think of it. From high up every area is on
  one map, and going to another changes the address and nothing else, so the
  model can fly there. The same huddlz are on the page as a list, for everyone
  who can't see the model or doesn't want to.

  A visitor walks around as a character they can dress up, and can leave a wave
  where a huddl meets. Waves from others arrive while the page is open.
  """
  use HuddlzWeb, :live_view

  import HuddlzWeb.Components.ListingCards, only: [day_rail: 1]
  import HuddlzWeb.Live.Helpers.HuddlCardHelpers, only: [rsvp_label: 1]

  alias Huddlz.Communities
  alias Huddlz.Outside
  alias Huddlz.Outside.Look
  alias Huddlz.Outside.Neighborhood
  alias Huddlz.Outside.Paper
  alias Huddlz.Outside.Wave
  alias HuddlzWeb.AuthReturnTo
  alias HuddlzWeb.HuddlSchedule
  alias HuddlzWeb.Layouts

  on_mount {HuddlzWeb.LiveUserAuth, :app}
  on_mount {HuddlzWeb.CountVisit, :outside}

  @weeks_ahead 8

  # As many as there is room for around a spot.
  @waving 8

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user
    if connected?(socket), do: Phoenix.PubSub.subscribe(Huddlz.PubSub, "outside:waves")

    areas =
      Outside.list_areas!(actor: user, load: [:neighborhoods], query: [sort: [inserted_at: :asc]])
      # Staff can read the hidden ones too.
      |> Enum.map(fn area ->
        %{area | neighborhoods: Enum.reject(area.neighborhoods, & &1.hidden)}
      end)
      |> Enum.reject(&(&1.neighborhoods == []))

    huddlz = huddlz_by_area(areas, user)

    {:ok,
     socket
     |> assign(:page_title, "Outside")
     |> assign(
       :meta_description,
       "Paper models of real neighborhoods that take on color where people have met at huddlz."
     )
     |> assign(areas: areas, area: nil, first: first_area(areas, huddlz, user), thanked: false)
     |> assign(:everywhere, Enum.map(areas, &on_map(&1, huddlz[&1.id] || [])))
     |> assign(:character, user && Outside.get_character!(user.id, actor: user))
     |> assign(:feedback, user && Outside.get_feedback!(user.id, actor: user))}
  end

  @impl true
  def handle_params(params, _uri, %{assigns: %{area: before} = assigns} = socket) do
    case Enum.find(assigns.areas, &(&1.id == params["area"])) || assigns.first do
      %{} = ^before -> {:noreply, socket}
      area when is_nil(before) -> {:noreply, socket |> open_area(area) |> assign_first(params)}
      area -> {:noreply, socket |> open_area(area) |> tell_model()}
    end
  end

  # The closest to where somebody lives, or else the one with the most coming up.
  defp first_area(areas, huddlz, user) do
    if home = home(user) do
      Enum.min_by(areas, &far(&1, home), fn -> nil end)
    else
      now = DateTime.utc_now()
      coming = fn area -> Enum.count(huddlz[area.id] || [], &(not over?(&1, now))) end
      Enum.max_by(areas, coming, fn -> nil end)
    end
  end

  defp over?(huddl, now), do: DateTime.before?(huddl.ends_at, now)

  defp home(%{home_latitude: latitude, home_longitude: longitude})
       when is_float(latitude) and is_float(longitude),
       do: {latitude, longitude}

  defp home(_nowhere), do: nil

  # How far a spot is from the middle of an area. Up to 1 it lies in it.
  defp far(area, spot) do
    {x, z} = Paper.meters(spot, {area.latitude, area.longitude})
    max(abs(x) / Paper.area_reach().x, abs(z) / Paper.area_reach().z)
  end

  defp open_area(socket, area) do
    %{areas: areas, current_user: user} = socket.assigns
    now = DateTime.utc_now()
    pins = pins(area, user)
    {over, coming} = Enum.split_with(pins, &over?(&1.huddl, now))

    socket
    |> assign(area: area, elsewhere: List.delete(areas, area), return_to: path_to(area))
    |> assign(coming: coming, over: Enum.reverse(over), listing: "coming")
    |> assign(:model, model(area, pins))
    |> assign_waves(Enum.map(pins, & &1.huddl.id))
  end

  # Somebody who lives far from all of it sees where it is first. A page that
  # reconnects keeps the model it has, unless `key` says it is about something
  # else, or a huddl has ended since.
  defp assign_first(%{assigns: %{area: area, model: model} = assigns} = socket, params) do
    home = home(assigns.current_user)

    socket
    |> assign(:away, area != nil and home != nil and far(area, home) > 1)
    |> assign(
      :key,
      :erlang.phash2({params["area"], model, assigns.everywhere, length(assigns.over)})
    )
  end

  defp tell_model(%{assigns: %{model: model, waves: waves}} = socket),
    do: push_event(socket, "outside:area", Map.put(model, :waves, drawn(waves)))

  defp path_to(nil), do: ~p"/outside"
  defp path_to(area), do: ~p"/outside?area=#{area.id}"

  # The model asks for what it shows once it has loaded.
  @impl true
  def handle_event("open", _params, socket) do
    %{model: model, waves: waves, everywhere: areas, away: away} = socket.assigns
    {:reply, Map.merge(model || %{}, %{waves: drawn(waves), areas: areas, away: away}), socket}
  end

  def handle_event("list", %{"what" => what}, socket) when what in ["coming", "over"],
    do: {:noreply, assign(socket, :listing, what)}

  def handle_event("waves", _params, socket),
    do: {:reply, %{waves: drawn(socket.assigns.waves)}, socket}

  def handle_event("dress", %{"look" => look}, socket) do
    # Someone who hasn't confirmed their email wears it until they leave.
    case Outside.dress(look, actor: socket.assigns.current_user) do
      {:ok, character} -> {:noreply, assign(socket, :character, character)}
      {:error, _reason} -> {:noreply, socket}
    end
  end

  # The same wave again takes it back.
  def handle_event("wave", %{"id" => id, "hello" => hello}, socket) do
    %{current_user: user, waves: waves} = socket.assigns

    result =
      case waves[id] do
        %{mine: %Wave{} = mine} ->
          if to_string(mine.hello) == hello,
            do: Outside.take_back_wave(mine, actor: user),
            else: Outside.leave_wave(id, hello, actor: user)

        _none ->
          Outside.leave_wave(id, hello, actor: user)
      end

    # It comes back like everybody's, through handle_info.
    if match?({:error, _reason}, result),
      do: {:noreply, put_flash(socket, :error, "Couldn't leave that wave. Please try again.")},
      else: {:noreply, socket}
  end

  def handle_event("like", %{"likes" => likes}, socket) do
    words = socket.assigns.feedback && socket.assigns.feedback.words
    give_feedback(socket, likes, words)
  end

  def handle_event("say", %{"feedback" => %{"words" => words}}, socket) do
    socket |> assign(:thanked, true) |> give_feedback(socket.assigns.feedback.likes, words)
  end

  @impl true
  def handle_info({:waves_changed, id}, socket) do
    if is_map_key(socket.assigns.waves, id) do
      waves = waves([id], socket.assigns.current_user)

      {:noreply,
       socket
       |> update(:waves, &Map.merge(&1, waves))
       |> push_event("outside:waves", %{waves: drawn(waves)})}
    else
      {:noreply, socket}
    end
  end

  def handle_info(_other, socket), do: {:noreply, socket}

  defp give_feedback(socket, likes, words) do
    case Outside.give_feedback(likes, words, actor: socket.assigns.current_user) do
      {:ok, feedback} ->
        {:noreply, assign(socket, :feedback, feedback)}

      {:error, _reason} ->
        {:noreply,
         socket
         |> assign(:thanked, false)
         |> put_flash(:error, "Couldn't save that. Please try again.")}
    end
  end

  # When huddlz are in every area, for the map of all of it.
  defp huddlz_by_area(areas, user) do
    neighborhoods = Enum.flat_map(areas, & &1.neighborhoods)

    user
    |> huddlz_outside([], select: [:latitude, :longitude, :starts_at, :ends_at, :time_zone])
    |> Enum.group_by(fn huddl ->
      case Neighborhood.holding(neighborhoods, {huddl.latitude, huddl.longitude}) do
        {place, _spot} -> place.area_id
        nil -> nil
      end
    end)
  end

  defp on_map(area, huddlz) do
    %{
      id: area.id,
      name: area.name,
      lat: area.latitude,
      lon: area.longitude,
      path: path_to(area),
      days: Enum.map(huddlz, &(&1 |> HuddlSchedule.local_starts_at() |> DateTime.to_date()))
    }
  end

  # Every public huddl with a spot in one of the area's neighborhoods, oldest
  # first.
  defp pins(nil, _user), do: []

  defp pins(%{neighborhoods: neighborhoods}, user) do
    {south, north} = neighborhoods |> Enum.map(& &1.latitude) |> Enum.min_max()
    {west, east} = neighborhoods |> Enum.map(& &1.longitude) |> Enum.min_max()

    user
    |> huddlz_outside(
      [
        latitude: [greater_than: south - 0.05, less_than: north + 0.05],
        longitude: [greater_than: west - 0.05, less_than: east + 0.05]
      ],
      load: [:rsvp_count, :attendance_state, :display_image_url, :group]
    )
    |> Enum.flat_map(fn huddl ->
      case Neighborhood.holding(neighborhoods, {huddl.latitude, huddl.longitude}) do
        {place, {x, z}} -> [%{huddl: huddl, place: place, x: round(x), z: round(z)}]
        nil -> []
      end
    end)
  end

  # An online huddl has its group's coordinates, which is nowhere to go.
  defp huddlz_outside(user, where, opts) do
    {select, opts} = Keyword.split(opts, [:select])
    ahead = DateTime.add(DateTime.utc_now(), @weeks_ahead * 7, :day)

    filter =
      [
        is_publicly_visible: true,
        event_type: [not_eq: :virtual],
        latitude: [is_nil: false],
        longitude: [is_nil: false],
        starts_at: [less_than: ahead]
      ] ++ where

    Communities.search_huddlz!(
      "",
      :all,
      nil,
      nil,
      nil,
      nil,
      nil,
      %{},
      [
        actor: user,
        page: false,
        query: [filter: [and: [filter]], sort: [starts_at: :asc]] ++ select
      ] ++ opts
    )
  end

  defp model(nil, _pins), do: nil

  # A neighborhood nobody has met in stays out, unless there is no other.
  defp model(area, pins) do
    met = MapSet.new(pins, & &1.place.id)

    places =
      case Enum.filter(area.neighborhoods, &(&1.id in met)) do
        [] -> area.neighborhoods
        places -> places
      end

    %{
      area: Map.take(area, [:id, :name, :latitude, :longitude, :time_zone]),
      sign_in: AuthReturnTo.path(~p"/sign-in", path_to(area)),
      map: ~p"/outside/maps/areas/#{area.id}",
      places: Enum.map(places, &place/1),
      huddlz: Enum.map(pins, &huddl/1)
    }
  end

  defp place(neighborhood) do
    %{
      id: neighborhood.id,
      name: neighborhood.name,
      lat: neighborhood.latitude,
      lon: neighborhood.longitude,
      reach: neighborhood.reach,
      map: ~p"/outside/maps/#{neighborhood.id}"
    }
  end

  defp huddl(%{huddl: huddl, place: place} = pin) do
    starts_at = HuddlSchedule.local_starts_at(huddl)
    ends_at = DateTime.shift_zone!(huddl.ends_at, huddl.time_zone)

    %{
      id: huddl.id,
      place: place.id,
      spot: spot(huddl),
      x: pin.x,
      z: pin.z,
      title: huddl.title,
      group: huddl.group.name,
      day: DateTime.to_date(starts_at),
      hour: starts_at.hour + starts_at.minute / 60,
      hours: NaiveDateTime.diff(ends_at, starts_at) / 3600,
      rsvps: huddl.rsvp_count,
      going: huddl.attendance_state == "confirmed",
      path: huddl_path(huddl)
    }
  end

  defp huddl_path(huddl), do: ~p"/groups/#{huddl.group.slug}/huddlz/#{huddl.id}"

  # What people call it: an address starts with the name of the place.
  defp spot(huddl), do: huddl.physical_location |> String.split([",", " · ", "\n"]) |> hd()

  # ---------- waves ----------

  defp assign_waves(socket, ids),
    do: assign(socket, :waves, waves(ids, socket.assigns.current_user))

  # For every huddl: the newest waves there, and the one this person left.
  defp waves(ids, user) do
    left = Outside.list_waves!(ids, actor: user) |> Enum.group_by(& &1.huddl_id)
    mine = if user, do: Outside.list_my_waves!(ids, actor: user), else: []
    mine = Map.new(mine, &{&1.huddl_id, &1})

    Map.new(ids, &{&1, %{left: left[&1] || [], mine: mine[&1]}})
  end

  # As the model draws them, for the huddlz that have any or just lost them.
  defp drawn(waves) do
    for {id, %{left: left, mine: mine}} <- waves, left != [] or map_size(waves) == 1, into: %{} do
      {id,
       %{
         count: length(left),
         mine: mine && mine.hello,
         people:
           for(
             wave <- Enum.take(left, @waving),
             do: wave.look |> Look.drawn() |> Map.put(:hello, Wave.hellos()[wave.hello])
           )
       }}
    end
  end

  defp waved(%{left: []}), do: nil
  defp waved(%{left: left}), do: ngettext("1 wave", "%{count} waves", length(left))

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      return_to={@return_to}
      unread_notification_count={@unread_notification_count}
      sidebar_owned_groups={@sidebar_owned_groups}
      active="outside"
    >
      <%!-- Other huddlz are another model, also when the page reconnects. --%>
      <div
        id={"outside-#{@key}"}
        class="outside"
        phx-hook="Outside"
        phx-mounted={JS.ignore_attributes("class")}
      >
        <h1 class="sr-only">Outside</h1>

        <div
          id={"outside-world-#{@key}"}
          class="outside-world"
          phx-update="ignore"
        >
          <canvas
            aria-label="A paper model of a real neighborhood. The same huddlz are in the list."
            data-canvas
          ></canvas>
          <p class="outside-loading" data-loading>Folding the city…</p>
          <p class="outside-title" data-title hidden></p>
          <div class="outside-tools">
            <button type="button" data-open-dress>Your look</button>
            <button type="button" data-open-list>List</button>
            <button type="button" data-pause>Pause</button>
          </div>
          <div data-signs></div>
          <div data-hellos aria-hidden="true"></div>
          <span class="outside-you" data-you hidden>you</span>

          <section class="outside-panel" aria-label="When and where" data-panel hidden>
            <div class="outside-zoom">
              <button type="button" aria-label="Closer" data-closer>+</button>
              <button type="button" aria-label="Wider" data-wider>−</button>
            </div>
            <div class="outside-over" data-over>
              <button type="button" data-wide>Whole area</button>
              <button type="button" data-country hidden>Whole country</button>
              <button type="button" data-next hidden></button>
            </div>
            <div
              class="outside-hills"
              role="slider"
              tabindex="0"
              aria-label="Time of the week"
              aria-valuemin="0"
              aria-valuemax="168"
              aria-valuenow="0"
              data-hills
            >
            </div>
            <div
              class="outside-year"
              role="slider"
              tabindex="0"
              aria-label="Which week"
              aria-valuemin="0"
              aria-valuenow="0"
              data-year
            >
            </div>
            <div class="outside-floor">
              <div data-clock>
                <p class="outside-when" data-when></p>
                <p class="outside-time"><span data-day></span> <span data-hour></span></p>
                <p class="outside-status" aria-live="polite" data-status></p>
              </div>
              <div class="outside-card" data-card hidden>
                <p class="outside-when" data-card-when></p>
                <h2 data-card-title></h2>
                <p data-card-where></p>
                <p data-card-going></p>
                <div class="outside-acts">
                  <button type="button" data-back>Back</button>
                  <span class="outside-turn" data-turn>
                    <button type="button" aria-label="Earlier" data-earlier>‹</button>
                    <span data-count></span>
                    <button type="button" aria-label="Later" data-later>›</button>
                  </span>
                  <%!-- The model fills in where this goes, once a huddl is picked. --%>
                  <a data-link data-phx-link="redirect" data-phx-link-state="push"></a>
                </div>
                <div class="outside-hello">
                  <p data-card-waves></p>
                  <%= cond do %>
                    <% is_nil(@current_user) -> %>
                      <.link navigate={AuthReturnTo.path(~p"/sign-in", @return_to)} data-sign-in>
                        Sign in to leave a wave
                      </.link>
                    <% is_nil(@current_user.confirmed_at) -> %>
                      <Layouts.confirmation_required action="leave a wave" />
                    <% true -> %>
                      <div role="group" aria-label="Leave a wave">
                        <button
                          :for={{hello, emoji} <- Wave.hellos()}
                          type="button"
                          aria-label={hello_label(hello)}
                          aria-pressed="false"
                          data-hello={hello}
                        >
                          {emoji}
                        </button>
                      </div>
                  <% end %>
                </div>
              </div>
              <.look_form look={(@character && @character.look) || %Look{}} user={@current_user} />
            </div>
          </section>
        </div>

        <section
          id="outside-list"
          class="outside-list"
          aria-label="The huddlz as a list"
          tabindex="-1"
          data-list
        >
          <.page_head title={if @area, do: "huddlz around #{@area.name}", else: "huddlz outside"}>
            <span :if={@elsewhere != []}>
              There are also huddlz in <span :for={area <- @elsewhere}><.link patch={path_to(area)}>{area.name}</.link></span>.
            </span>
          </.page_head>
          <p :if={@area} class="outside-no-model">
            The model didn’t open. It needs 3D graphics, which some browsers don’t have on.
            Here is everything on it.
          </p>
          <div class="scope-tabs" role="group" aria-label="Which huddlz">
            <button
              :for={
                {what, label, pins} <- [
                  {"coming", "Coming up", @coming},
                  {"over", "Past", @over}
                ]
              }
              type="button"
              class={["scope-tab", @listing == what && "is-active"]}
              aria-pressed={to_string(@listing == what)}
              phx-click="list"
              phx-value-what={what}
            >
              {label} <span class="outside-count">{length(pins)}</span>
            </button>
          </div>
          <.pins
            :if={@listing == "coming"}
            heading="Coming up"
            pins={@coming}
            waves={@waves}
            waving={can_wave?(@current_user)}
            empty="Nothing is coming up around here yet."
          />
          <.pins
            :if={@listing == "over"}
            heading="Already happened"
            pins={@over}
            waves={@waves}
            waving={can_wave?(@current_user)}
            empty="Nothing has happened around here yet."
          />
          <p class="outside-source">
            These are the public huddlz around here. Streets, buildings and shores are from <a
              href="https://www.openstreetmap.org/copyright"
              target="_blank"
              rel="noopener"
            >© OpenStreetMap contributors</a>,
            and the map of the country is from Natural Earth. The people walking around are made up.
            The ones who stand and wave are real people who left a wave, and nobody can see who.
          </p>
          <button type="button" class="outside-back" data-close-list>
            <.icon name="hero-sun" /> Back outside
          </button>
        </section>

        <section
          class="outside-say"
          aria-label="What do you think?"
          phx-mounted={JS.ignore_attributes("inert")}
          data-say
        >
          <p :if={!@feedback}><strong>Outside is an experiment.</strong> Do you like it?</p>
          <p :if={@feedback} role="status">
            {if @thanked, do: "Thanks. We read every one of these.", else: "Thanks for telling us."}
          </p>
          <%= cond do %>
            <% is_nil(@current_user) -> %>
              <a href="mailto:support@huddlz.com?subject=Outside">Tell us what you’d change</a>
            <% is_nil(@current_user.confirmed_at) -> %>
              <Layouts.confirmation_required action="tell us" />
            <% true -> %>
              <div class="outside-like" role="group" aria-label="Do you like it?">
                <button
                  :for={{label, likes} <- [{"Yes", true}, {"Not really", false}]}
                  type="button"
                  phx-click={JS.push("like", value: %{likes: likes})}
                  aria-pressed={to_string(@feedback != nil and @feedback.likes == likes)}
                >
                  {label}
                </button>
              </div>
              <.form
                :let={f}
                :if={@feedback}
                for={%{"words" => @feedback.words}}
                as={:feedback}
                id="outside-feedback"
                phx-submit="say"
              >
                <label for={f[:words].id}>What would you change?</label>
                <input
                  type="text"
                  id={f[:words].id}
                  name={f[:words].name}
                  value={f[:words].value}
                  maxlength="1000"
                  autocomplete="off"
                />
                <button>Send</button>
              </.form>
          <% end %>
        </section>
      </div>
    </Layouts.app>
    """
  end

  attr :look, :any, required: true
  attr :user, :any, required: true

  # Every choice carries what the model draws for it, so that the character
  # changes before the server has heard. Without an account there is no server
  # to tell, and the browser keeps it.
  defp look_form(assigns) do
    ~H"""
    <form
      id="outside-look"
      class="outside-dress"
      aria-label="Your look"
      phx-change={@user && "dress"}
      phx-auto-recover="ignore"
      data-dress
      data-keep={if @user, do: "account", else: "browser"}
      hidden
    >
      <fieldset :for={{field, label, part, choices} <- look_choices()} data-part={part}>
        <legend>{label}</legend>
        <label :for={{value, name, drawn} <- choices}>
          <input
            type="radio"
            name={"look[#{field}]"}
            value={to_string(value)}
            checked={Map.fetch!(@look, field) == value}
            data-drawn={drawn}
          />
          <span :if={color?(drawn)} class="outside-color" style={"--color: #{drawn}"}>
            <span class="sr-only">{name}</span>
          </span>
          <span :if={!color?(drawn)} class="outside-shape">{name}</span>
        </label>
      </fieldset>
      <Layouts.confirmation_required
        :if={@user && is_nil(@user.confirmed_at)}
        action="keep your look"
      />
      <button type="button" data-dressed>Done</button>
    </form>
    """
  end

  defp look_choices do
    [
      {:skin, "Skin", "skin",
       for({value, color} <- Look.skins(), do: {value, "Tone #{value}", color})},
      {:cut, "Hair", "style", named(Look.cuts())},
      {:hair, "Hair or cap", "hair", named(Look.hairs())},
      {:top, "Top", "coat", named(Look.clothes())},
      {:dress, "Shape", "flare", [{false, "Shirt", 0}, {true, "Dress", 0.55}]},
      {:bottoms, "Legs", "legs", named(Look.clothes())}
    ]
  end

  defp named(choices) do
    for {value, drawn} <- choices, do: {value, value |> to_string() |> String.capitalize(), drawn}
  end

  defp color?(drawn), do: is_binary(drawn)

  defp can_wave?(%{confirmed_at: %DateTime{}}), do: true
  defp can_wave?(_visitor), do: false

  defp hello_label(:hi), do: "Hi"
  defp hello_label(:party), do: "Can’t wait"
  defp hello_label(:love), do: "Love it here"
  defp hello_label(:laugh), do: "So much fun"

  attr :heading, :string, required: true
  attr :pins, :list, required: true
  attr :waves, :map, required: true
  attr :waving, :boolean, required: true
  attr :empty, :string, required: true

  defp pins(assigns) do
    ~H"""
    <section aria-label={@heading}>
      <p :if={@pins == []} class="cal-agenda cal-agenda-quiet">{@empty}</p>
      <div :if={@pins != []} class="cal-agenda">
        <div :for={{day, pins} <- by_day(@pins)} class="cal-agenda-day">
          <.day_rail day={day} month={if @heading == "Coming up", do: "%b", else: "%b %Y"} />
          <ul class="cal-agenda-entries">
            <.pin :for={pin <- pins} pin={pin} waves={@waves[pin.huddl.id]} waving={@waving} />
          </ul>
        </div>
      </div>
    </section>
    """
  end

  attr :pin, :map, required: true
  attr :waves, :map, required: true
  attr :waving, :boolean, required: true

  defp pin(%{pin: %{huddl: huddl, place: place}} = assigns) do
    assigns = assign(assigns, huddl: huddl, place: place)

    ~H"""
    <li class="outside-row">
      <.link navigate={huddl_path(@huddl)} class="cal-agenda-entry">
        <div class="cal-agenda-thumb">
          <.cover_fallback name={@huddl.group.name} />
          <.cover_image
            :if={@huddl.display_image_url}
            id={"outside-cover-#{@huddl.id}"}
            class="cal-agenda-thumb-img"
            image_url={@huddl.display_image_url}
          />
        </div>
        <div class="cal-agenda-body">
          <time class="cal-agenda-time" datetime={DateTime.to_iso8601(@huddl.starts_at)}>
            {HuddlSchedule.start_time(@huddl)}
          </time>
          <span class="cal-agenda-title">{@huddl.title}</span>
          <span class="cal-agenda-meta">
            <span>{spot(@huddl)}, {@place.name}</span>
            <span :if={@huddl.rsvp_count > 0} class="dot" aria-hidden="true"></span>
            <span :if={@huddl.rsvp_count > 0}>{rsvp_label(@huddl)}</span>
          </span>
        </div>
      </.link>
      <div :if={waved(@waves) || @waving} class="outside-waved">
        <span :if={waved(@waves)}>{waved(@waves)}</span>
        <.button
          :if={@waving}
          class="btn-sm"
          phx-click="wave"
          phx-value-id={@huddl.id}
          phx-value-hello={(@waves.mine || %{hello: :hi}).hello}
          aria-label={"Wave at #{@huddl.title}"}
          aria-pressed={to_string(@waves.mine != nil)}
        >
          {if @waves.mine, do: "You waved", else: "👋 Wave"}
        </.button>
      </div>
    </li>
    """
  end

  defp by_day(pins) do
    pins
    |> Enum.map(&{&1.huddl |> HuddlSchedule.local_starts_at() |> DateTime.to_date(), &1})
    |> Enum.chunk_by(&elem(&1, 0))
    |> Enum.map(fn [{date, %{huddl: huddl}} | _] = day ->
      today = huddl.time_zone |> DateTime.now!() |> DateTime.to_date()
      {%{date: date, today?: date == today, other_month?: true}, Enum.map(day, &elem(&1, 1))}
    end)
  end
end
