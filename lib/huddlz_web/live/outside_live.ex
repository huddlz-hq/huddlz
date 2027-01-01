defmodule HuddlzWeb.OutsideLive do
  @moduledoc """
  Outside at `/outside`: paper models of real neighborhoods that take on color
  where huddlz have met (`assets/js/outside`).

  This is an experiment. It shows only what anyone can open, one neighborhood
  at a time, and asks people what they think of it. The same huddlz are on the
  page as a list, for everyone who can't see the model or doesn't want to.
  """
  use HuddlzWeb, :live_view

  alias Huddlz.Accounts
  alias Huddlz.Communities
  alias HuddlzWeb.HuddlSchedule
  alias HuddlzWeb.Layouts

  on_mount {HuddlzWeb.LiveUserAuth, :app}

  # A neighborhood is its middle, how many meters it goes, and a file of its
  # streets and buildings. `scripts/outside` makes the files.
  @places [
    %{file: "st-augustine", name: "St. Augustine", at: {29.9075, -81.314}, reach: 2900},
    %{
      file: "jacksonville-beach",
      name: "Jacksonville Beach",
      at: {30.2905, -81.3965},
      reach: 1800
    },
    %{file: "county-road-210", name: "County Road 210", at: {30.07008, -81.49119}, reach: 1800},
    %{file: "bartram-park", name: "Bartram Park", at: {30.14211, -81.55029}, reach: 1800},
    %{file: "southside", name: "Southside", at: {30.24713, -81.58257}, reach: 1800},
    %{
      file: "st-augustine-beach",
      name: "St. Augustine Beach",
      at: {29.8565, -81.2725},
      reach: 1800
    }
  ]

  # All of them lie between these, so the rest of the world stays in the database.
  {latitudes, longitudes} = @places |> Enum.map(& &1.at) |> Enum.unzip()
  @latitudes Enum.min_max(latitudes)
  @longitudes Enum.min_max(longitudes)
  @margin 0.05

  @weeks_ahead 8

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user
    now = DateTime.utc_now()

    pins = pins(user, now)
    {over, coming} = Enum.split_with(pins, &DateTime.before?(&1.huddl.ends_at, now))

    {:ok,
     socket
     |> assign(:page_title, "Outside")
     |> assign(
       :meta_description,
       "Paper models of real neighborhoods that take on color where people have met at huddlz."
     )
     |> assign(coming: coming, over: Enum.reverse(over), thanked: false)
     |> assign(:model, %{
       coast: ~p"/neighborhoods/coast.json",
       places: Enum.map(@places, &place/1),
       huddlz: Enum.map(pins, &huddl/1)
     })
     |> assign(:feedback, user && Accounts.get_outside_feedback!(user.id, actor: user))}
  end

  # The model asks for what it shows once it has loaded.
  @impl true
  def handle_event("open", _params, socket), do: {:reply, socket.assigns.model, socket}

  def handle_event("like", %{"likes" => likes}, socket) do
    words = socket.assigns.feedback && socket.assigns.feedback.words
    give_feedback(socket, likes, words)
  end

  def handle_event("say", %{"feedback" => %{"words" => words}}, socket) do
    socket |> assign(:thanked, true) |> give_feedback(socket.assigns.feedback.likes, words)
  end

  defp give_feedback(socket, likes, words) do
    case Accounts.give_outside_feedback(likes, words, actor: socket.assigns.current_user) do
      {:ok, feedback} ->
        {:noreply, assign(socket, :feedback, feedback)}

      {:error, _reason} ->
        {:noreply,
         socket
         |> assign(:thanked, false)
         |> put_flash(:error, "Couldn't save that. Please try again.")}
    end
  end

  # Every public huddl with a spot in one of the neighborhoods, oldest first.
  # An online one has its group's coordinates, which is nowhere to go.
  defp pins(user, now) do
    {south, north} = @latitudes
    {west, east} = @longitudes
    until = DateTime.add(now, @weeks_ahead * 7, :day)

    Communities.search_huddlz!("", :all, nil, nil, nil, nil, nil, %{},
      actor: user,
      page: false,
      query: [
        filter: [
          is_publicly_visible: true,
          event_type: [not_eq: :virtual],
          latitude: [greater_than: south - @margin, less_than: north + @margin],
          longitude: [greater_than: west - @margin, less_than: east + @margin],
          starts_at: [less_than: until]
        ],
        sort: [starts_at: :asc]
      ],
      load: [:rsvp_count, :attendance_state, :group]
    )
    |> Enum.flat_map(fn huddl ->
      for %{at: at, reach: reach} = place <- @places,
          {x, z} = meters(huddl, at),
          :math.sqrt(x * x + z * z) < reach,
          do: %{huddl: huddl, place: place, x: round(x), z: round(z)}
    end)
  end

  # East and south of a neighborhood's middle.
  defp meters(huddl, {latitude, longitude}) do
    {(huddl.longitude - longitude) * :math.cos(latitude * :math.pi() / 180) * 111_320,
     (latitude - huddl.latitude) * 110_574}
  end

  defp place(%{file: file, name: name, at: {latitude, longitude}, reach: reach}) do
    %{
      file: file,
      name: name,
      lat: latitude,
      lon: longitude,
      reach: reach,
      map: map_path(file)
    }
  end

  defp map_path(file), do: static_path(HuddlzWeb.Endpoint, "/neighborhoods/#{file}.json")

  defp huddl(%{huddl: huddl, place: place} = pin) do
    starts_at = HuddlSchedule.local_starts_at(huddl)
    ends_at = DateTime.shift_zone!(huddl.ends_at, huddl.time_zone)

    %{
      place: place.name,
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

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      return_to={~p"/outside"}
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
            <button type="button" data-open-list>List</button>
            <button type="button" data-pause>Pause</button>
          </div>
          <div data-signs></div>
          <span class="outside-you" data-you hidden>you</span>

          <section class="outside-panel" aria-label="When and where" data-panel hidden>
            <div class="outside-zoom">
              <button type="button" aria-label="Closer" data-closer>+</button>
              <button type="button" aria-label="Wider" data-wider>−</button>
            </div>
            <div class="outside-over" data-over>
              <button type="button" data-wide>Whole coast</button>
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
              </div>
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
          <.pins heading="Coming up" pins={@coming} empty="Nothing is coming up around here yet." />
          <.pins heading="Already happened" pins={@over} />
          <p class="outside-source">
            These are the public huddlz around here, with how many people RSVPd. Streets, buildings
            and shores are from <a
              href="https://www.openstreetmap.org/copyright"
              target="_blank"
              rel="noopener"
            >© OpenStreetMap contributors</a>.
            The people walking around are made up.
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

  attr :heading, :string, required: true
  attr :pins, :list, required: true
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
        </li>
      </ul>
    </section>
    """
  end
end
