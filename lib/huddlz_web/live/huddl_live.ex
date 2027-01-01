defmodule HuddlzWeb.HuddlLive do
  @moduledoc """
  LiveView at `/discover`. Renders combined search across huddlz and groups —
  the active resource type is selected by the `?scope=huddlz|groups` URL param
  (defaults to `huddlz`). The legacy `?yours=hosting|attending` param scopes
  the huddl results to the actor's relationship; it is huddl-only and ignored
  under `scope=groups`. This view is shared by anonymous and signed-in users.
  """
  use HuddlzWeb, :live_view

  import HuddlzWeb.Components.ListingCards, only: [group_card: 1, huddl_card: 1]
  import HuddlzWeb.GroupUpdates, only: [follow: 2, skip_waiting_huddl_changes: 0]
  import HuddlzWeb.Live.Helpers.ParamHelpers
  import HuddlzWeb.Moments, only: [starts_and_ends: 1, wake_at: 2]

  alias Huddlz.Communities
  alias Huddlz.TimeZone
  alias HuddlzWeb.AuthReturnTo
  alias HuddlzWeb.Layouts
  alias HuddlzWeb.Live.Helpers.BrowserTimeZone
  require Logger

  @huddl_card_loads [
    :status,
    :rsvp_count,
    :visible_virtual_link,
    :display_image_url,
    :distance_miles,
    :group
  ]
  @page_size 20
  @default_distance 25

  @chips [
    {"Type", :event_type_filter,
     [{"in_person", "In person"}, {"virtual", "Online"}, {"hybrid", "Hybrid"}]},
    {"When", :date_filter,
     [{"upcoming", "All upcoming"}, {"this_week", "This week"}, {"this_month", "This month"}]}
  ]

  @orders [{:soonest, "Soonest"}, {:newest, "Newest"}, {:nearest, "Nearest"}]

  # What the address leaves unsaid.
  @defaults %{
    scope: :huddlz,
    yours: :all,
    event_type_filter: nil,
    date_filter: "upcoming",
    sort: :soonest,
    page: 1
  }

  on_mount {HuddlzWeb.LiveUserAuth, :app}
  on_mount {HuddlzWeb.CountVisit, :discover}

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns[:current_user]

    {:ok,
     socket
     |> follow([:published])
     |> assign(
       browser_time_zone: BrowserTimeZone.for_socket(socket),
       home: home(user),
       live_navigation?: live_navigation?(socket),
       new_count: 0,
       read_at: DateTime.utc_now(),
       results_loading?: false,
       search_ref: nil
     )}
  end

  defp home(nil), do: {nil, nil, nil, nil}

  defp home(user),
    do: {user.home_location, user.home_latitude, user.home_longitude, user.home_time_zone}

  # A mount reached by live navigation renders before its results exist, so
  # the shell (and a skeleton grid) paints first and the search runs off the
  # socket. Full page loads keep the results in the first render, and filter
  # patches stay synchronous because they finish within the loading delay.
  defp live_navigation?(socket) do
    connected?(socket) and is_binary(get_connect_params(socket)["_live_referer"])
  end

  @impl true
  def handle_params(params, _url, socket) do
    scope = parse_scope(params["scope"])
    yours = parse_yours(params["yours"], scope)

    if yours != :all and is_nil(socket.assigns.current_user) do
      {:noreply,
       socket
       |> put_flash(:error, "Sign in to view #{page_title(scope, yours)}.")
       |> push_navigate(to: AuthReturnTo.path(~p"/sign-in", socket.assigns.auth_return_to))}
    else
      page = parse_page(params["page"])
      canonical_url = url(~p"/discover?#{params}")

      socket =
        socket
        |> assign(:scope, scope)
        |> assign(:yours, yours)
        |> assign(:page_title, page_title(scope, yours))
        |> assign(:canonical_url, canonical_url)
        |> assign(:meta, %{url: canonical_url})
        |> assign_filters_from_params(params)

      if socket.assigns.live_navigation? do
        {:noreply, socket |> assign(:live_navigation?, false) |> start_search(page)}
      else
        {:noreply, socket |> perform_search(page) |> patch_page_overflow(page)}
      end
    end
  end

  defp patch_page_overflow(socket, page) do
    total_pages = socket.assigns.page_info.total_pages

    if page > total_pages,
      do: push_patch(socket, to: same_filters_path(socket.assigns, page: total_pages)),
      else: socket
  end

  defp start_search(socket, page) do
    ref = make_ref()
    input = search_input(socket.assigns)

    socket
    |> assign(:search_ref, ref)
    |> assign(results_loading?: true, nothing_near?: false, noindex?: false)
    |> start_async({:search, ref, page}, fn -> search_results(input, page) end)
  end

  @search_input_keys [
    :scope,
    :yours,
    :search_query,
    :event_type_filter,
    :date_filter,
    :distance_miles,
    :sort,
    :location_active,
    :location_lat,
    :location_lng,
    :location_time_zone,
    :browser_time_zone,
    :current_user
  ]

  # Everything the search reads, as a plain map so the async task never
  # carries the socket's assigns.
  defp search_input(assigns), do: Map.take(assigns, @search_input_keys)

  @impl true
  def handle_async({:search, ref, page}, {:ok, results}, %{assigns: %{search_ref: ref}} = socket) do
    {:noreply,
     socket
     |> show_results(results)
     |> patch_page_overflow(page)}
  end

  def handle_async(
        {:search, ref, _page},
        {:exit, reason},
        %{assigns: %{search_ref: ref}} = socket
      ) do
    Logger.warning("Discover search crashed: #{inspect(reason)}")

    {:noreply,
     assign(socket,
       results: [],
       page_info: page_info(0, 1, @page_size),
       farther_count: 0,
       nothing_near?: false,
       results_loading?: false,
       search_ref: nil,
       noindex?: false
     )}
  end

  def handle_async({:search, _stale_ref, _page}, _result, socket), do: {:noreply, socket}

  defp assign_filters_from_params(socket, params) do
    {text, lat, lng, time_zone} = parse_location(params, socket.assigns.home)
    location_active = not (is_nil(lat) or is_nil(lng) or is_nil(time_zone))

    assign(socket,
      search_query: normalize_query(params["q"]),
      event_type_filter: one_of(params["event_type"], ~w(in_person virtual hybrid), nil),
      date_filter:
        one_of(params["date_filter"], ~w(upcoming this_week this_month past all), "upcoming"),
      distance_miles: parse_distance(params["distance"] || params["distance_miles"]),
      sort: parse_sort(params["sort"], location_active),
      location_text: text,
      location_lat: lat,
      location_lng: lng,
      location_time_zone: time_zone,
      location_active: location_active
    )
  end

  defp parse_sort("newest", _location_active), do: :newest
  defp parse_sort("nearest", true), do: :nearest
  defp parse_sort(_, _location_active), do: :soonest

  @nowhere {nil, nil, nil, nil}

  defp parse_location(%{"lat" => lat, "lng" => lng} = params, _home)
       when is_binary(lat) and is_binary(lng) do
    with {lat, ""} <- Float.parse(lat),
         {lng, ""} <- Float.parse(lng),
         true <- TimeZone.canonical?(params["time_zone"]) do
      {params["location"], lat, lng, params["time_zone"]}
    else
      _ -> @nowhere
    end
  end

  # The home location fills in only while the address says nothing about
  # place, so clearing it does not bring it back.
  defp parse_location(params, home) do
    if is_nil(params["lat"]) and is_nil(params["lng"]) and not is_map_key(params, "cleared"),
      do: home,
      else: @nowhere
  end

  defp parse_scope("groups"), do: :groups
  defp parse_scope(_), do: :huddlz

  # `?yours=` is huddl-only — ignore under scope=groups
  defp parse_yours(_, :groups), do: :all
  defp parse_yours("hosting", _), do: :hosting
  defp parse_yours("attending", _), do: :attending
  defp parse_yours(_, _), do: :all

  defp normalize_query(nil), do: nil

  defp normalize_query(query) do
    query = String.trim(query)
    if query != "", do: query
  end

  defp one_of(value, allowed, default), do: if(value in allowed, do: value, else: default)

  # No distance means any distance, which is the slider's last step, past 100 miles.
  defp parse_distance(val) when val in ["any", "105"], do: nil

  defp parse_distance(val) when is_binary(val) do
    case Integer.parse(val) do
      {n, _} when n in 5..100 -> n
      _ -> @default_distance
    end
  end

  defp parse_distance(val) when is_integer(val) and val in 5..100, do: val
  defp parse_distance(_), do: @default_distance

  defp page_title(_scope, :hosting), do: "huddlz you're hosting"
  defp page_title(_scope, :attending), do: "huddlz you're attending"
  defp page_title(scope, :all), do: to_string(scope)

  @impl true
  def handle_event("clear_filters", _params, socket) do
    send_update(HuddlzWeb.Live.LocationAutocomplete,
      id: "location-autocomplete",
      value: nil,
      latitude: nil,
      longitude: nil
    )

    everything = [search_query: nil, event_type_filter: nil, date_filter: nil, sort: nil]

    {:noreply,
     push_patch(socket,
       to: discover_path(socket.assigns, [location_cleared?: true] ++ everything)
     )}
  end

  def handle_event("distance_change", %{"distance_miles" => raw}, socket) do
    distance = parse_distance(raw)

    if distance == socket.assigns.distance_miles,
      do: {:noreply, socket},
      else:
        {:noreply,
         push_patch(socket, to: discover_path(socket.assigns, distance_miles: distance))}
  end

  @impl true
  def handle_info(
        {:location_selected, "location-autocomplete",
         %{display_text: text, latitude: lat, longitude: lng, time_zone: time_zone}},
        %{assigns: assigns} = socket
      ) do
    path =
      discover_path(assigns,
        location_active: true,
        location_text: text,
        location_lat: lat,
        location_lng: lng,
        location_time_zone: time_zone,
        # A first place starts from the usual distance, so the address leaves it out.
        distance_miles: if(assigns.location_active, do: assigns.distance_miles, else: "")
      )

    {:noreply, push_patch(socket, to: path)}
  end

  def handle_info({:location_cleared, "location-autocomplete"}, socket) do
    if socket.assigns.location_active,
      do: {:noreply, push_patch(socket, to: anywhere_path(socket.assigns))},
      else: {:noreply, socket}
  end

  def handle_info({change, _id}, socket)
      when change in [:huddl_changed, :group_changed, :group_membership_changed] do
    skip_waiting_huddl_changes()
    {:noreply, refresh(socket)}
  end

  def handle_info(:moment_passed, socket), do: {:noreply, refresh(socket)}

  # Without a place there is nothing to be nearest to.
  defp anywhere_path(%{sort: :nearest} = assigns),
    do: discover_path(assigns, location_cleared?: true, sort: @defaults.sort)

  defp anywhere_path(assigns), do: discover_path(assigns, location_cleared?: true)

  # This page's address with `changes` made to the filters it shows. The page
  # number starts over unless it is one of them.
  defp discover_path(assigns, changes) do
    filters = Map.merge(assigns, Map.new(changes))

    params =
      Enum.reject(
        [
          scope: filters.scope,
          yours: filters.yours,
          q: filters.search_query,
          event_type: filters.event_type_filter,
          date_filter: filters.date_filter,
          sort: filters.sort
        ] ++ location_params(filters) ++ [page: filters[:page]],
        fn {key, value} -> value in [nil, "", @defaults[key]] end
      )

    if params == [], do: ~p"/discover", else: ~p"/discover?#{params}"
  end

  # The same, also carrying that the home location has been cleared.
  defp same_filters_path(assigns, changes),
    do: discover_path(assigns, [location_cleared?: location_cleared?(assigns)] ++ changes)

  defp location_cleared?(assigns) do
    {_text, home_lat, home_lng, _time_zone} = assigns.home
    not (assigns.location_active or is_nil(home_lat) or is_nil(home_lng))
  end

  # The place a search from the top bar stays near.
  defp search_place(assigns),
    do: location_params(Map.put(assigns, :location_cleared?, location_cleared?(assigns)))

  defp farther_path(assigns), do: discover_path(assigns, distance_miles: nil, sort: :nearest)

  # A chip that is already on turns itself off.
  defp toggle_path(assigns, filter, value) do
    value = if assigns[filter] == value, do: @defaults[filter], else: value
    discover_path(assigns, [{filter, value}])
  end

  defp location_params(%{location_cleared?: true}), do: [cleared: 1]

  defp location_params(%{location_active: true} = filters) do
    [
      location: filters.location_text || "",
      lat: filters.location_lat,
      lng: filters.location_lng,
      time_zone: filters.location_time_zone,
      distance: filters.distance_miles || "any"
    ]
  end

  defp location_params(_filters), do: []

  defp perform_search(socket, page),
    do: show_results(socket, search_results(search_input(socket.assigns), page))

  # Whatever a search still running in the background finds is out of date.
  defp show_results(socket, found) do
    socket
    |> assign(found)
    |> assign(results_loading?: false, search_ref: nil, new_count: 0)
    |> follow_results(found.results)
  end

  # The cards change or go where they stand, whatever page they would be on by
  # now, and the next ones fill the room at the end. Huddlz published since are
  # only counted, until the reader asks for them.
  defp refresh(%{assigns: %{results_loading?: true}} = socket), do: socket

  defp refresh(%{assigns: %{page_info: %{current_page: page}} = assigns} = socket) do
    ids = Enum.map(assigns.results, & &1.id)
    input = search_input(assigns)

    with {:ok, %{results: listed}} <- search(input, only: ids, page: [limit: @page_size]),
         %{failed?: false} = found <- search_results(input, page) do
      kept = for id <- ids, result <- listed, result.id == id, do: result

      {new, next} =
        found.results
        |> Enum.reject(&(&1.id in ids))
        |> Enum.split_with(&new?(&1, assigns.read_at))

      results = Enum.take(kept ++ next, @page_size)

      if kept == [] do
        socket |> show_results(found) |> patch_page_overflow(page)
      else
        socket
        |> assign(%{found | results: results, read_at: assigns.read_at})
        # A page that is one too many by now still leads back to the others.
        |> update(:page_info, &%{&1 | total_pages: max(&1.total_pages, page)})
        |> assign(:new_count, length(new))
        |> follow_results(results ++ new)
      end
    else
      # The list stays as it is while the database can't answer.
      _failed -> socket
    end
  end

  defp new?(%{published_at: published_at}, read_at), do: DateTime.after?(published_at, read_at)
  defp new?(_group, _read_at), do: false

  defp follow_results(%{assigns: %{scope: :huddlz}} = socket, huddlz) do
    socket
    |> follow(Enum.flat_map(huddlz, &[huddl: &1.id, details: &1.group_id]))
    |> wake_at(starts_and_ends(huddlz))
  end

  defp follow_results(%{assigns: %{scope: :groups}} = socket, groups) do
    socket
    |> follow(Enum.flat_map(groups, &[details: &1.id, members: &1.id]))
    |> wake_at([])
  end

  defp search_results(assigns, page) do
    read_at = DateTime.utc_now()
    paging = [limit: @page_size, offset: (page - 1) * @page_size, count: true]

    {results, count} =
      case search(assigns, page: paging) do
        {:ok, %{results: results, count: count}} ->
          {results, count}

        {:error, reason} ->
          Logger.warning("Discover search failed: #{inspect(reason)}")
          {[], nil}
      end

    page_info = page_info(count, page, @page_size)

    %{
      results: results,
      failed?: is_nil(count),
      read_at: read_at,
      page_info: page_info,
      farther_count: farther_count(assigns, page_info),
      nothing_near?: nothing_near?(assigns, page_info),
      noindex?: count == 0 and results == [] and public_filtered_search?(assigns)
    }
  end

  # How many huddlz the distance limit leaves out, counted once the reader has
  # reached the end of the ones within it.
  defp farther_count(
         %{scope: :huddlz, location_active: true, distance_miles: miles} = assigns,
         page_info
       )
       when is_integer(miles) do
    if page_info.current_page >= page_info.total_pages,
      do: max(count_within(assigns, nil) - page_info.total_count, 0),
      else: 0
  end

  defp farther_count(_assigns, _page_info), do: 0

  defp nothing_near?(
         %{scope: :huddlz, location_active: true, distance_miles: nil} = assigns,
         page_info
       ),
       do: page_info.total_count > 0 and count_within(assigns, @default_distance) == 0

  defp nothing_near?(_assigns, _page_info), do: false

  defp count_within(assigns, distance_miles) do
    case search(%{assigns | distance_miles: distance_miles}, page: [limit: 1, count: true]) do
      {:ok, %{count: count}} -> count
      {:error, _reason} -> 0
    end
  end

  defp search(%{scope: :huddlz} = assigns, opts) do
    {lat, lng} =
      if assigns.location_active,
        do: {assigns.location_lat, assigns.location_lng},
        else: {nil, nil}

    time_zone =
      if assigns.location_active,
        do: assigns.location_time_zone,
        else: assigns.browser_time_zone

    Communities.search_huddlz(
      assigns.search_query,
      assigns.date_filter,
      assigns.event_type_filter,
      lat,
      lng,
      assigns.distance_miles,
      if(assigns.yours != :all, do: assigns.yours),
      %{search_time_zone: time_zone},
      actor: assigns.current_user,
      query: [filter: [has_readable_group: true] ++ only(opts), sort: sort_fields(assigns.sort)],
      load: @huddl_card_loads,
      page: opts[:page]
    )
  end

  defp search(%{scope: :groups} = assigns, opts) do
    filters =
      if assigns.location_active and assigns.distance_miles,
        do: %{
          search_latitude: assigns.location_lat,
          search_longitude: assigns.location_lng,
          distance_miles: assigns.distance_miles
        },
        else: %{}

    Communities.search_groups(
      assigns.search_query,
      filters,
      actor: assigns.current_user,
      query: [filter: [is_public: true] ++ only(opts)],
      load: [:current_image_url, :member_count],
      page: opts[:page]
    )
  end

  defp only(opts), do: if(ids = opts[:only], do: [id: [in: ids]], else: [])

  defp sort_fields(:newest), do: [inserted_at: :desc]
  defp sort_fields(:nearest), do: [distance_miles: :asc_nils_last, starts_at: :asc]
  defp sort_fields(:soonest), do: [starts_at: :asc]

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      return_to={@auth_return_to}
      unread_notification_count={@unread_notification_count}
      sidebar_owned_groups={@sidebar_owned_groups}
      active="discover"
      query={@search_query || ""}
      search_place={search_place(assigns)}
    >
      <div class="page-head">
        <div>
          <h1 id="discover-title" tabindex="-1">{discover_h1(@scope, @yours, @search_query)}</h1>
          <p :if={@yours == :all}>{discover_subtitle(assigns)}</p>
        </div>
      </div>

      <div :if={@yours != :all} class="discover-back">
        <.link patch={same_filters_path(assigns, yours: :all)} class="muted">
          ← All huddlz
        </.link>
      </div>

      <div class="discover-bar">
        <div class="scope-tabs">
          <.link
            patch={same_filters_path(assigns, scope: :huddlz)}
            class={["scope-tab", @scope == :huddlz && "is-active"]}
            aria-current={@scope == :huddlz && "page"}
          >
            Huddlz
          </.link>
          <.link
            patch={same_filters_path(assigns, scope: :groups, yours: :all)}
            class={["scope-tab", @scope == :groups && "is-active"]}
            aria-current={@scope == :groups && "page"}
          >
            Groups
          </.link>
          <.link navigate={~p"/outside"} class="scope-tab">Outside</.link>
        </div>

        <div class="filter-group" role="group" aria-label="Where">
          <.live_component
            module={HuddlzWeb.Live.LocationAutocomplete}
            id="location-autocomplete"
            variant={:filter_pill}
            value={@location_text}
            latitude={@location_lat}
            longitude={@location_lng}
            placeholder="Anywhere"
          />
          <%!-- A `<form>` wraps the slider so phx-change emits a clean
                `name=value` payload. `display: contents` flattens the form so
                it doesn't perturb the .filter-distance flex layout. --%>
          <form
            :if={@location_active}
            id="distance-filter-form"
            class="filter-distance"
            phx-change="distance_change"
            style="display:contents"
          >
            <label for="distance" class={["filter-label", is_nil(@distance_miles) && "sr-only"]}>
              {if @distance_miles, do: "within", else: "Distance"}
            </label>
            <input
              id="distance"
              type="range"
              name="distance_miles"
              min="5"
              max="105"
              step="5"
              value={@distance_miles || 105}
              aria-valuetext={distance_label(@distance_miles)}
              phx-debounce="200"
            />
            <output for="distance" class="filter-distance-value">
              {distance_label(@distance_miles)}
            </output>
          </form>
        </div>
      </div>

      <div :if={@scope == :huddlz} class="filter-bar">
        <div
          :for={{label, filter, options} <- chips()}
          class="filter-group chip-group"
          role="group"
          aria-label={label}
        >
          <.chip
            :for={{value, text} <- options}
            patch={toggle_path(assigns, filter, value)}
            active={assigns[filter] == value}
          >
            {text}
          </.chip>
        </div>
      </div>

      <div
        id="discover-results"
        data-stale-on-patch
        aria-busy={to_string(@results_loading?)}
      >
        <%= if @results_loading? do %>
          <div class="discover-meta" aria-hidden="true">
            <span class="skel skel-line skel-count"></span>
          </div>
          <.card_skeleton_grid label={"Loading #{@scope}"} />
        <% else %>
          <div class="discover-new" role="status">
            <.button :if={@new_count > 0} variant={:primary} phx-click={show_new(assigns)}>
              Show {new_label(@new_count)}
            </.button>
          </div>
          <div class="discover-meta">
            <span>{result_count_label(@page_info.total_count, @scope)}</span>
            <%!-- When nothing matches, the empty state offers the way out. --%>
            <%= if any_filter_active?(assigns) and (@results != [] or @farther_count > 0) do %>
              <span aria-hidden="true">·</span>
              <button type="button" phx-click="clear_filters" class="button-link">
                Clear filters
              </button>
            <% end %>
            <div
              :if={@scope == :huddlz and @results != []}
              class="chip-group sort-group"
              role="group"
              aria-label="Sort"
            >
              <.chip
                :for={{value, text} <- orders()}
                :if={value != :nearest or @location_active}
                patch={toggle_path(assigns, :sort, value)}
                active={@sort == value}
              >
                {text}
              </.chip>
            </div>
          </div>

          <%= cond do %>
            <% @results == [] and @farther_count > 0 -> %>
              <.empty_state icon="hero-map-pin" title={"Nothing near #{place_name(assigns)} yet"}>
                {farther_away(assigns)}
                <:action>
                  <.button variant={:primary} patch={farther_path(assigns)}>
                    Show {@farther_count} farther away
                  </.button>
                  <.button
                    :if={@yours == :all}
                    variant={:secondary}
                    navigate={start_huddl_path(@sidebar_owned_groups)}
                  >
                    Start the first one
                  </.button>
                </:action>
              </.empty_state>
            <% @results == [] -> %>
              <.discover_empty {empty_state_copy(assigns)} clearable={any_filter_active?(assigns)} />
            <% true -> %>
              <div class="grid" data-live-list>
                <%= for result <- @results do %>
                  <.huddl_card
                    :if={@scope == :huddlz}
                    id={"huddl-#{result.id}"}
                    huddl={result}
                    label={result.group.name}
                    cover_id={"huddl-card-cover-#{result.id}"}
                    distance={result.distance_miles}
                  />
                  <.group_card
                    :if={@scope == :groups}
                    group={result}
                    cover_id={"discover-group-cover-#{result.id}"}
                  />
                <% end %>
              </div>
              <.pagination
                :if={@page_info.total_pages > 1}
                id="discovery-pagination"
                current_page={@page_info.current_page}
                total_pages={@page_info.total_pages}
                page_path={&same_filters_path(assigns, page: &1)}
              />
              <p :if={@farther_count > 0} class="discover-farther">
                {farther_than_limit(assigns)}
                <.link patch={farther_path(assigns)} class="button-link">Show those</.link>
              </p>
          <% end %>
        <% end %>
      </div>
    </Layouts.app>
    """
  end

  attr :icon, :string, required: true
  attr :title, :string, required: true
  attr :body, :string, required: true
  attr :clearable, :boolean, required: true

  defp discover_empty(assigns) do
    ~H"""
    <.empty_state icon={@icon} title={@title}>
      {@body}
      <:action :if={@clearable}>
        <.button variant={:secondary} type="button" phx-click="clear_filters">
          Clear filters
        </.button>
      </:action>
    </.empty_state>
    """
  end

  defp chips, do: @chips
  defp orders, do: @orders

  defp discover_h1(scope, yours, _) when yours != :all, do: page_title(scope, yours)
  defp discover_h1(scope, _, nil), do: "Browse #{scope}"
  defp discover_h1(_, _, query), do: "Results for “#{query}”"

  defp discover_subtitle(%{nothing_near?: true} = assigns),
    do: "Nothing near #{place_name(assigns)} yet, so these are farther away."

  defp discover_subtitle(%{scope: :huddlz} = assigns) do
    base =
      if assigns.search_query,
        do: "Showing huddlz that match your search",
        else: "Find a huddl worth showing up to"

    near =
      if assigns.location_text && assigns.distance_miles, do: " near #{assigns.location_text}"

    "#{base}#{near}."
  end

  defp discover_subtitle(%{search_query: nil}), do: "Communities organizing huddlz."
  defp discover_subtitle(_assigns), do: "Groups matching your search."

  # "Cleveland, OH, USA" is "Cleveland" in a sentence.
  defp place_name(%{location_text: text}) when text in [nil, ""], do: "here"
  defp place_name(%{location_text: text}), do: text |> String.split(",") |> hd()

  defp farther_away(%{farther_count: count, search_query: query}) do
    about = if query, do: " for “#{query}”"
    "#{result_count_label(count, :huddlz)}#{about} #{verb_for(count)} farther away."
  end

  defp farther_than_limit(%{farther_count: count} = assigns) do
    "#{count} more #{verb_for(count)} farther than #{assigns.distance_miles} miles " <>
      "from #{place_name(assigns)}."
  end

  defp verb_for(1), do: "is"
  defp verb_for(_count), do: "are"

  # Someone who organizes one group starts its next huddl; anyone else chooses
  # or creates the group first.
  defp start_huddl_path([group]), do: ~p"/groups/#{group.slug}/huddlz/new"
  defp start_huddl_path([]), do: ~p"/groups/new"
  defp start_huddl_path(_groups), do: ~p"/organize"

  defp distance_label(nil), do: "Any distance"
  defp distance_label(miles), do: "#{miles} mi"

  defp result_count_label(1, :huddlz), do: "1 huddl"
  defp result_count_label(1, :groups), do: "1 group"
  defp result_count_label(count, scope), do: "#{count} #{scope}"

  # The same page again, from its top.
  defp show_new(assigns) do
    assigns
    |> same_filters_path(page: assigns.page_info.current_page)
    |> JS.patch()
    |> JS.focus(to: "#discover-title")
  end

  defp new_label(1), do: "1 new huddl"
  defp new_label(count), do: "#{count} new huddlz"

  defp any_filter_active?(assigns) do
    not is_nil(assigns.search_query) or not is_nil(assigns.event_type_filter) or
      assigns.date_filter != "upcoming" or assigns.location_active or assigns.sort != :soonest
  end

  defp public_filtered_search?(assigns) do
    is_nil(assigns.current_user) and assigns.yours == :all and narrowing_filter_active?(assigns)
  end

  defp narrowing_filter_active?(assigns) do
    not is_nil(assigns.search_query) or assigns.location_active or
      (assigns.scope == :huddlz and
         (not is_nil(assigns.event_type_filter) or
            assigns.date_filter in ["this_week", "this_month", "past"]))
  end

  defp empty_state_copy(%{scope: :groups}) do
    %{
      icon: "hero-user-group",
      title: "No groups found",
      body: "No groups match this search. Try Huddlz or change your filters."
    }
  end

  defp empty_state_copy(%{yours: :hosting}) do
    %{
      icon: "hero-calendar",
      title: "Nothing you're hosting",
      body: "You aren't hosting any huddlz that match."
    }
  end

  defp empty_state_copy(%{yours: :attending}) do
    %{
      icon: "hero-calendar",
      title: "Nothing you're attending",
      body: "You aren't attending any huddlz that match."
    }
  end

  defp empty_state_copy(%{scope: :huddlz} = assigns) do
    if any_filter_active?(assigns) do
      %{
        icon: "hero-magnifying-glass",
        title: "Nothing matches those filters",
        body: "No huddlz match this search. Try Groups or change your filters."
      }
    else
      %{
        icon: "hero-calendar",
        title: "Nothing coming up",
        body: "No upcoming huddlz right now."
      }
    end
  end
end
