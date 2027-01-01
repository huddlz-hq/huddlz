defmodule HuddlzWeb.OutsideLive do
  @moduledoc """
  Outside at `/outside`: paper models of real neighborhoods that take on color
  where huddlz have met (`assets/js/outside`).

  This is an experiment. It shows only what anyone can open, one area at a
  time, and asks people what they think of it. The same huddlz are on the page
  as a list, for everyone who can't see the model or doesn't want to.

  A visitor walks around as a character they can dress up, and can leave a wave
  where a huddl meets. Waves from others arrive while the page is open.
  """
  use HuddlzWeb, :live_view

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
  def mount(params, _session, socket) do
    user = socket.assigns.current_user
    now = DateTime.utc_now()
    if connected?(socket), do: Phoenix.PubSub.subscribe(Huddlz.PubSub, "outside:waves")

    areas =
      Outside.list_areas!(actor: user, load: [:neighborhoods], query: [sort: [inserted_at: :asc]])
      # Staff can read the hidden ones too.
      |> Enum.map(fn area ->
        %{area | neighborhoods: Enum.reject(area.neighborhoods, & &1.hidden)}
      end)
      |> Enum.reject(&(&1.neighborhoods == []))

    area = area(areas, params["area"], user)
    pins = pins(area, user, now)
    {over, coming} = Enum.split_with(pins, &DateTime.before?(&1.huddl.ends_at, now))

    {:ok,
     socket
     |> assign(:page_title, "Outside")
     |> assign(
       :meta_description,
       "Paper models of real neighborhoods that take on color where people have met at huddlz."
     )
     |> assign(coming: coming, over: Enum.reverse(over), thanked: false)
     |> assign(elsewhere: List.delete(areas, area), return_to: path_to(area, areas))
     |> assign(:model, model(area, pins))
     |> assign(:character, user && Outside.get_character!(user.id, actor: user))
     |> assign(:feedback, user && Outside.get_feedback!(user.id, actor: user))
     |> assign_waves(Enum.map(pins, & &1.huddl.id))}
  end

  # The one asked for, or the one somebody lives in, or the first there was.
  defp area(areas, id, user) do
    Enum.find(areas, &(&1.id == id)) || home_area(areas, user) || List.first(areas)
  end

  defp home_area(areas, %{home_latitude: latitude, home_longitude: longitude})
       when is_float(latitude) and is_float(longitude) do
    Enum.find(areas, fn area ->
      {x, z} = Paper.meters({latitude, longitude}, {area.latitude, area.longitude})
      abs(x) < Paper.area_reach().x and abs(z) < Paper.area_reach().z
    end)
  end

  defp home_area(_areas, _no_home), do: nil

  defp path_to(area, [first | _]) when area != first, do: ~p"/outside?area=#{area.id}"
  defp path_to(_area, _areas), do: ~p"/outside"

  # The model asks for what it shows once it has loaded.
  @impl true
  def handle_event("open", _params, socket) do
    %{model: model, waves: waves} = socket.assigns
    {:reply, Map.put(model || %{}, :waves, drawn(waves)), socket}
  end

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

  # Every public huddl with a spot in one of the area's neighborhoods, oldest
  # first. An online one has its group's coordinates, which is nowhere to go.
  defp pins(nil, _user, _now), do: []

  defp pins(%{neighborhoods: neighborhoods}, user, now) do
    {south, north} = neighborhoods |> Enum.map(& &1.latitude) |> Enum.min_max()
    {west, east} = neighborhoods |> Enum.map(& &1.longitude) |> Enum.min_max()

    Communities.search_huddlz!("", :all, nil, nil, nil, nil, nil, %{},
      actor: user,
      page: false,
      query: [
        filter: [
          is_publicly_visible: true,
          event_type: [not_eq: :virtual],
          latitude: [greater_than: south - 0.05, less_than: north + 0.05],
          longitude: [greater_than: west - 0.05, less_than: east + 0.05],
          starts_at: [less_than: DateTime.add(now, @weeks_ahead * 7, :day)]
        ],
        sort: [starts_at: :asc]
      ],
      load: [:rsvp_count, :attendance_state, :group]
    )
    |> Enum.flat_map(fn huddl ->
      case Neighborhood.holding(neighborhoods, {huddl.latitude, huddl.longitude}) do
        {place, {x, z}} -> [%{huddl: huddl, place: place, x: round(x), z: round(z)}]
        nil -> []
      end
    end)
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
      area: Map.take(area, [:name, :latitude, :longitude, :time_zone]),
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
        id={"outside-#{:erlang.phash2(@model)}"}
        class="outside"
        phx-hook="Outside"
        phx-mounted={JS.ignore_attributes("class")}
      >
        <h1 class="sr-only">Outside</h1>

        <div
          id={"outside-world-#{:erlang.phash2(@model)}"}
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
              <button type="button" data-next hidden></button>
              <.link :for={area <- Enum.take(@elsewhere, 3)} navigate={~p"/outside?area=#{area.id}"}>
                {area.name}
              </.link>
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
                      <.link navigate={AuthReturnTo.path(~p"/sign-in", @return_to)}>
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

        <dialog
          id="outside-list"
          class="outside-list"
          aria-labelledby="outside-list-title"
          phx-mounted={JS.ignore_attributes("open")}
          data-list
        >
          <div class="outside-list-bar">
            <h2 id="outside-list-title">Every huddl, as a list</h2>
            <form method="dialog"><button>Close</button></form>
          </div>
          <p class="outside-no-model">
            The model didn’t open. It needs 3D graphics, which some browsers don’t have on.
            Here is everything on it.
          </p>
          <p :if={@elsewhere != []} class="outside-elsewhere">
            Huddlz also meet in
            <.link :for={area <- @elsewhere} navigate={~p"/outside?area=#{area.id}"}>{area.name}</.link>
          </p>
          <.pins
            heading="Coming up"
            pins={@coming}
            waves={@waves}
            waving={can_wave?(@current_user)}
            empty="Nothing is coming up around here yet."
          />
          <.pins
            heading="Already happened"
            pins={@over}
            waves={@waves}
            waving={can_wave?(@current_user)}
          />
          <p class="outside-source">
            These are the public huddlz around here, with how many people RSVPd. Streets, buildings
            and shores are from <a
              href="https://www.openstreetmap.org/copyright"
              target="_blank"
              rel="noopener"
            >© OpenStreetMap contributors</a>.
            The people walking around are made up. The ones who stand and wave are real people who
            left a wave, and nobody can see who.
          </p>
        </dialog>

        <section class="outside-say" aria-label="What do you think?">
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
  attr :empty, :string, default: nil

  defp pins(assigns) do
    ~H"""
    <section :if={@pins != [] or @empty} aria-label={@heading}>
      <h3>{@heading}</h3>
      <p :if={@pins == []}>{@empty}</p>
      <ul>
        <li :for={%{huddl: huddl, place: place} <- @pins}>
          <.link navigate={huddl_path(huddl)}>{huddl.title}</.link>
          <span>{HuddlSchedule.format_range(huddl)}</span>
          <span>{spot(huddl)}, {place.name}</span>
          <span :if={waved(@waves[huddl.id]) || @waving} class="outside-waved">
            {waved(@waves[huddl.id])}
            <button
              :if={@waving}
              type="button"
              phx-click="wave"
              phx-value-id={huddl.id}
              phx-value-hello={(@waves[huddl.id].mine || %{hello: :hi}).hello}
              aria-label={"Wave at #{huddl.title}"}
              aria-pressed={to_string(@waves[huddl.id].mine != nil)}
            >
              {if @waves[huddl.id].mine, do: "You waved", else: "👋 Wave"}
            </button>
          </span>
        </li>
      </ul>
    </section>
    """
  end
end
