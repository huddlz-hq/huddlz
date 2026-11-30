defmodule HuddlzWeb.HuddlLive do
  @moduledoc """
  LiveView at `/discover`. Renders combined search across huddlz and groups —
  the active resource type is selected by the `?scope=huddlz|groups` URL param
  (defaults to `huddlz`). The legacy `?yours=hosting|attending` param scopes
  the huddl results to the actor's relationship; it is huddl-only and ignored
  under `scope=groups`. Personal sections live on the dedicated routes
  (`/huddlz`, `/groups`); this view is shared by anonymous and
  signed-in users.
  """
  use HuddlzWeb, :live_view

  import HuddlzWeb.Live.Helpers.HuddlCardHelpers
  import HuddlzWeb.Live.Helpers.ParamHelpers

  alias Huddlz.Communities
  alias Huddlz.TimeZone
  alias HuddlzWeb.AuthReturnTo
  alias HuddlzWeb.Layouts
  alias HuddlzWeb.Live.Helpers.BrowserTimeZone
  require Logger

  @huddl_card_loads [:status, :rsvp_count, :visible_virtual_link, :display_image_url, :group]
  @page_size 20

  on_mount {HuddlzWeb.LiveUserAuth, :live_user_optional}
  on_mount {HuddlzWeb.LiveUserAuth, :app}

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns[:current_user]
    browser_time_zone = BrowserTimeZone.for_socket(socket)

    {:ok,
     socket
     |> assign(:browser_time_zone, browser_time_zone)
     |> assign(:default_location_text, user && user.home_location)
     |> assign(:default_location_lat, user && user.home_latitude)
     |> assign(:default_location_lng, user && user.home_longitude)
     |> assign(:default_location_time_zone, user && user.home_time_zone)
     |> assign(:live_navigation?, live_navigation?(socket))
     |> assign(:results_loading?, false)
     |> assign(:search_ref, nil)
     |> assign_search_defaults()}
  end

  # A mount reached by live navigation renders before its results exist, so
  # the shell (and a skeleton grid) paints first and the search runs off the
  # socket. Full page loads keep the results in the first render, and filter
  # patches stay synchronous because they finish within the loading delay.
  defp live_navigation?(socket) do
    connected?(socket) and is_binary(get_connect_params(socket)["_live_referer"])
  end

  defp assign_search_defaults(socket) do
    assign(socket,
      search_query: nil,
      event_type_filter: nil,
      date_filter: "upcoming",
      distance_miles: 25,
      location_text: socket.assigns.default_location_text,
      location_lat: socket.assigns.default_location_lat,
      location_lng: socket.assigns.default_location_lng,
      location_time_zone: socket.assigns.default_location_time_zone,
      location_active:
        not is_nil(socket.assigns.default_location_lat) and
          not is_nil(socket.assigns.default_location_lng),
      scope: :huddlz,
      yours: :all,
      sort: :soonest,
      huddls: [],
      groups: [],
      page_info: %{total_pages: 1, current_page: 1, total_count: 0},
      search_succeeded?: false,
      noindex?: false
    )
  end

  @impl true
  def handle_params(params, _url, socket) do
    scope = parse_scope(params["scope"])
    yours = parse_yours(params["yours"], scope)

    if yours != :all and is_nil(socket.assigns.current_user) do
      {:noreply,
       socket
       |> put_flash(:error, "Sign in to view #{sign_in_prompt(yours)}.")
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

    if page > total_pages do
      cleared? = location_explicitly_cleared?(socket.assigns)

      path =
        scoped_path(socket.assigns.scope, socket.assigns.yours, form_params_from_assigns(socket),
          override_location_with_cleared: cleared?,
          page: total_pages
        )

      push_patch(socket, to: path)
    else
      socket
    end
  end

  defp start_search(socket, page) do
    ref = make_ref()
    input = search_input(socket.assigns)

    socket
    |> assign(:search_ref, ref)
    |> assign(:results_loading?, true)
    |> assign(:search_succeeded?, false)
    |> assign(:noindex?, false)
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
    socket =
      socket
      |> assign(results)
      |> assign(results_loading?: false, search_ref: nil)

    {:noreply,
     socket
     |> assign(:noindex?, noindex_empty_discovery?(socket.assigns))
     |> patch_page_overflow(page)}
  end

  def handle_async(
        {:search, ref, _page},
        {:exit, reason},
        %{assigns: %{search_ref: ref}} = socket
      ) do
    Logger.warning("Discover search crashed: #{inspect(reason)}")

    {:noreply,
     socket
     |> assign(huddls: [], groups: [], page_info: empty_page_info())
     |> assign(
       results_loading?: false,
       search_succeeded?: false,
       search_ref: nil,
       noindex?: false
     )}
  end

  def handle_async({:search, _stale_ref, _page}, _result, socket), do: {:noreply, socket}

  defp assign_filters_from_params(socket, params) do
    {location_text, location_lat, location_lng, location_time_zone, location_active} =
      parse_location_params(params, socket)

    socket
    |> assign(:search_query, normalize_string(params["q"]))
    |> assign(:event_type_filter, normalize_event_type(params["event_type"]))
    |> assign(:date_filter, normalize_date_filter(params["date_filter"]))
    |> assign(:distance_miles, parse_distance(params["distance"] || params["distance_miles"]))
    |> assign(:sort, parse_sort(params["sort"]))
    |> assign(:location_text, location_text)
    |> assign(:location_lat, location_lat)
    |> assign(:location_lng, location_lng)
    |> assign(:location_time_zone, location_time_zone)
    |> assign(:location_active, location_active)
  end

  defp parse_sort("newest"), do: :newest
  defp parse_sort(_), do: :soonest

  defp parse_location_params(params, socket) do
    case {params["lat"], params["lng"]} do
      {lat_str, lng_str} when is_binary(lat_str) and is_binary(lng_str) ->
        with {lat, ""} <- Float.parse(lat_str),
             {lng, ""} <- Float.parse(lng_str),
             time_zone when is_binary(time_zone) <- valid_time_zone(params["time_zone"]) do
          {params["location"], lat, lng, time_zone, true}
        else
          _ -> {nil, nil, nil, nil, false}
        end

      _ ->
        # Honor the user's home_location pre-fill ONLY when no lat/lng are in the
        # URL — once they explicitly clear, don't auto-resurrect.
        if params["lat"] == nil and params["lng"] == nil and
             not Map.has_key?(params, "cleared") do
          {socket.assigns.default_location_text, socket.assigns.default_location_lat,
           socket.assigns.default_location_lng, socket.assigns.default_location_time_zone,
           not is_nil(socket.assigns.default_location_lat) and
             not is_nil(socket.assigns.default_location_lng) and
             not is_nil(socket.assigns.default_location_time_zone)}
        else
          {nil, nil, nil, nil, false}
        end
    end
  end

  defp parse_scope("groups"), do: :groups
  defp parse_scope(_), do: :huddlz

  # `?yours=` is huddl-only — ignore under scope=groups
  defp parse_yours(_, :groups), do: :all
  defp parse_yours("hosting", _), do: :hosting
  defp parse_yours("attending", _), do: :attending
  defp parse_yours(_, _), do: :all

  defp normalize_string(nil), do: nil
  defp normalize_string(""), do: nil
  defp normalize_string(s) when is_binary(s), do: s |> String.trim() |> nilify_blank()

  defp nilify_blank(""), do: nil
  defp nilify_blank(s), do: s

  defp normalize_event_type(s) when s in ["in_person", "virtual", "hybrid"], do: s
  defp normalize_event_type(_), do: nil

  defp normalize_date_filter(s) when s in ["upcoming", "this_week", "this_month", "past", "all"],
    do: s

  defp normalize_date_filter(_), do: "upcoming"

  defp parse_distance(val) when is_binary(val) do
    case Integer.parse(val) do
      {n, _} when n in 5..100 -> n
      _ -> 25
    end
  end

  defp parse_distance(val) when is_integer(val) and val in 5..100, do: val
  defp parse_distance(_), do: 25

  defp page_title(:groups, _), do: "groups"
  defp page_title(:huddlz, :hosting), do: "huddlz you're hosting"
  defp page_title(:huddlz, :attending), do: "huddlz you're attending"
  defp page_title(:huddlz, :all), do: "huddlz"

  defp skeleton_label(:groups), do: "Loading groups"
  defp skeleton_label(:huddlz), do: "Loading huddlz"

  defp sign_in_prompt(:hosting), do: "huddlz you're hosting"
  defp sign_in_prompt(:attending), do: "huddlz you're attending"

  @impl true
  def handle_event("clear_filters", _params, socket) do
    send_update(HuddlzWeb.Live.LocationAutocomplete,
      id: "location-autocomplete",
      value: nil,
      latitude: nil,
      longitude: nil
    )

    {:noreply,
     push_patch(socket,
       to:
         scoped_path(socket.assigns.scope, socket.assigns.yours, %{},
           override_location_with_cleared: true
         )
     )}
  end

  def handle_event("distance_change", %{"distance_miles" => raw}, socket) do
    new_distance = parse_distance(raw)

    if new_distance == socket.assigns.distance_miles do
      {:noreply, socket}
    else
      params =
        socket
        |> form_params_from_assigns()
        |> Map.put("distance_miles", Integer.to_string(new_distance))

      {:noreply,
       push_patch(socket,
         to: scoped_path(socket.assigns.scope, socket.assigns.yours, params)
       )}
    end
  end

  @impl true
  def handle_info(
        {:location_selected, "location-autocomplete",
         %{display_text: text, latitude: lat, longitude: lng, time_zone: time_zone}},
        socket
      ) do
    merged =
      socket
      |> form_params_from_assigns()
      |> Map.merge(%{
        "location" => text,
        "lat" => Float.to_string(lat),
        "lng" => Float.to_string(lng),
        "time_zone" => time_zone
      })

    {:noreply,
     push_patch(socket, to: scoped_path(socket.assigns.scope, socket.assigns.yours, merged))}
  end

  def handle_info({:location_cleared, "location-autocomplete"}, socket) do
    if socket.assigns.location_active do
      merged = form_params_from_assigns(socket)

      {:noreply,
       push_patch(socket,
         to:
           scoped_path(socket.assigns.scope, socket.assigns.yours, merged,
             override_location_with_cleared: true
           )
       )}
    else
      {:noreply, socket}
    end
  end

  defp scoped_path(scope, yours, form_params, opts \\ []) do
    cleared? = Keyword.get(opts, :override_location_with_cleared, false)
    page = Keyword.get(opts, :page, 1)

    base = current_filter_params(form_params, cleared?) ++ page_params(page)

    params =
      base
      |> put_yours(yours)
      |> put_scope(scope)

    case params do
      [] -> ~p"/discover"
      params -> ~p"/discover?#{params}"
    end
  end

  defp page_params(page) when is_integer(page) and page > 1,
    do: [{"page", Integer.to_string(page)}]

  defp page_params(_), do: []

  defp current_filter_params(form_params, cleared?) do
    non_location_params(form_params)
    |> Kernel.++(location_params(form_params, cleared?))
    |> Enum.reject(&drop_param?/1)
  end

  defp non_location_params(form_params) do
    [
      {"q", form_params["query"]},
      {"event_type", form_params["event_type"]},
      {"date_filter", form_params["date_filter"] || "upcoming"},
      {"sort", form_params["sort"] || "soonest"}
    ]
  end

  defp location_params(_form_params, true), do: [{"cleared", "1"}]

  defp location_params(form_params, false) do
    if form_params["lat"] && form_params["lng"] do
      [
        {"location", form_params["location"] || ""},
        {"lat", form_params["lat"]},
        {"lng", form_params["lng"]},
        {"time_zone", form_params["time_zone"]},
        {"distance", form_params["distance_miles"]}
      ]
    else
      []
    end
  end

  defp drop_param?({_, ""}), do: true
  defp drop_param?({_, nil}), do: true
  defp drop_param?({"date_filter", "upcoming"}), do: true
  defp drop_param?({"sort", "soonest"}), do: true
  defp drop_param?(_), do: false

  defp put_yours(params, :all), do: params
  defp put_yours(params, yours), do: [{"yours", Atom.to_string(yours)} | params]

  defp put_scope(params, :huddlz), do: params
  defp put_scope(params, :groups), do: [{"scope", "groups"} | params]

  defp perform_search(socket, page) do
    socket = assign(socket, search_results(search_input(socket.assigns), page))
    assign(socket, :noindex?, noindex_empty_discovery?(socket.assigns))
  end

  defp search_results(%{scope: :huddlz} = assigns, page) do
    offset = (page - 1) * @page_size

    main_page =
      run_search(build_search_args(assigns), assigns[:current_user],
        relationship: yours_to_relationship(assigns.yours),
        page: [limit: @page_size, offset: offset, count: true]
      )

    {huddls, distances} = load_results_with_distances(main_page, assigns)
    page_info = extract_page_info(main_page)

    page_info =
      if offset > 0,
        do: Map.put(page_info, :current_page, div(offset, @page_size) + 1),
        else: page_info

    %{
      huddls: Enum.zip(huddls, distances),
      groups: [],
      page_info: page_info,
      search_succeeded?: match?({:ok, _}, main_page)
    }
  end

  defp search_results(%{scope: :groups} = assigns, page) do
    {groups, total, succeeded?} = list_groups(assigns, page, assigns[:current_user])

    page_info =
      if total > 0 do
        %{
          total_pages: ceil(total / @page_size),
          current_page: page,
          total_count: total
        }
      else
        empty_page_info()
      end

    %{huddls: [], groups: groups, page_info: page_info, search_succeeded?: succeeded?}
  end

  defp empty_page_info, do: %{total_pages: 1, current_page: 1, total_count: 0}

  defp build_search_args(assigns) do
    {search_lat, search_lng, distance} =
      if assigns.location_active do
        {assigns.location_lat, assigns.location_lng, assigns.distance_miles}
      else
        {nil, nil, nil}
      end

    event_type_atom =
      if assigns.event_type_filter && assigns.event_type_filter != "",
        do: String.to_existing_atom(assigns.event_type_filter),
        else: nil

    %{
      query: assigns.search_query,
      date_filter: String.to_existing_atom(assigns.date_filter),
      event_type: event_type_atom,
      search_latitude: search_lat,
      search_longitude: search_lng,
      distance_miles: distance,
      search_time_zone:
        if(assigns.location_active and assigns.location_time_zone,
          do: assigns.location_time_zone,
          else: assigns.browser_time_zone
        ),
      sort: assigns.sort
    }
  end

  defp yours_to_relationship(:hosting), do: :hosting
  defp yours_to_relationship(:attending), do: :attending
  defp yours_to_relationship(:all), do: nil

  defp run_search(args, actor, opts) do
    Communities.search_huddlz_in_time_zone(
      args.query,
      args.date_filter,
      args.event_type,
      args.search_latitude,
      args.search_longitude,
      args.distance_miles,
      Keyword.get(opts, :relationship),
      args.search_time_zone,
      actor: actor,
      query: [sort: sort_fields(args.sort)],
      page: Keyword.get(opts, :page, []),
      load: @huddl_card_loads
    )
  end

  defp sort_fields(:newest), do: [inserted_at: :desc]
  defp sort_fields(:soonest), do: [starts_at: :asc]

  defp list_groups(assigns, page, actor) do
    filters = %{
      search_latitude: if(assigns.location_active, do: assigns.location_lat),
      search_longitude: if(assigns.location_active, do: assigns.location_lng),
      distance_miles: assigns.distance_miles
    }

    case Communities.search_groups(assigns.search_query, filters,
           actor: actor,
           query: [filter: [is_public: true]],
           load: [:current_image_url, :member_count],
           page: [
             limit: @page_size,
             offset: (page - 1) * @page_size,
             count: true
           ]
         ) do
      {:ok, %{results: results, count: count}} ->
        {results, count || 0, true}

      {:error, reason} ->
        Logger.warning("HuddlLive group search failed: #{inspect(reason)}")
        {[], 0, false}
    end
  end

  defp load_results_with_distances({:ok, %{results: results}}, assigns) do
    dists = compute_distances(results, assigns)
    {results, dists}
  end

  defp load_results_with_distances({:error, reason}, _assigns) do
    Logger.warning("Huddl search failed: #{inspect(reason)}")
    {[], []}
  end

  defp load_results_with_distances(_, _assigns), do: {[], []}

  defp compute_distances(huddls, %{location_active: false}) do
    List.duplicate(nil, length(huddls))
  end

  defp compute_distances(huddls, assigns) do
    origin = {assigns.location_lat, assigns.location_lng}

    Enum.map(huddls, fn h ->
      if h.latitude && h.longitude,
        do: Huddlz.Geocoding.distance_miles(origin, {h.latitude, h.longitude}),
        else: nil
    end)
  end

  defp extract_page_info({:ok, %Ash.Page.Offset{count: count, limit: limit, offset: offset}}) do
    total_pages = if count && count > 0, do: ceil(count / limit), else: 1
    current_page = if offset && limit > 0, do: div(offset, limit) + 1, else: 1

    %{
      total_pages: total_pages,
      current_page: current_page,
      total_count: count || 0
    }
  end

  defp extract_page_info({:ok, %Ash.Page.Keyset{count: count, limit: limit}}) do
    total_pages = if count && count > 0, do: ceil(count / limit), else: 1

    %{
      total_pages: total_pages,
      current_page: 1,
      total_count: count || 0
    }
  end

  defp extract_page_info(_) do
    %{
      total_pages: 1,
      current_page: 1,
      total_count: 0
    }
  end

  defp pagination_path(page, assigns) do
    scoped_path(assigns.scope, assigns.yours, form_params_from_assigns(assigns),
      override_location_with_cleared: location_explicitly_cleared?(assigns),
      page: page
    )
  end

  defp filter_url(overrides, assigns) do
    params = Map.merge(form_params_from_assigns(assigns), overrides)
    scoped_path(assigns.scope, assigns.yours, params)
  end

  defp date_toggle_url(target, assigns) do
    new_value = if assigns.date_filter == target, do: "upcoming", else: target
    filter_url(%{"date_filter" => new_value}, assigns)
  end

  defp format_toggle_url(target, assigns) do
    new_value = if assigns.event_type_filter == target, do: nil, else: target
    filter_url(%{"event_type" => new_value}, assigns)
  end

  defp sort_toggle_url(target, assigns) do
    new_value = if Atom.to_string(assigns.sort) == target, do: "soonest", else: target
    filter_url(%{"sort" => new_value}, assigns)
  end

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
    >
      <div class="page-head">
        <div>
          <h1>{discover_h1(@scope, @yours, @search_query)}</h1>
          <p :if={discover_subtitle(@scope, @yours, @search_query, @location_text)}>
            {discover_subtitle(@scope, @yours, @search_query, @location_text)}
          </p>
        </div>
      </div>

      <div :if={@yours != :all} class="discover-back">
        <.link patch={view_all_path(:all, assigns)} class="muted">
          ← All huddlz
        </.link>
      </div>

      <div class="scope-tabs">
        <.link
          patch={chip_path(:huddlz, assigns)}
          class={["scope-tab", @scope == :huddlz && "is-active"]}
          aria-current={@scope == :huddlz && "page"}
        >
          Huddlz
        </.link>
        <.link
          patch={chip_path(:groups, assigns)}
          class={["scope-tab", @scope == :groups && "is-active"]}
          aria-current={@scope == :groups && "page"}
        >
          Groups
        </.link>
      </div>

      <div class="filter-bar">
        <div class="filter-group">
          <span class="filter-label">Within</span>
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
            <input
              id="distance"
              type="range"
              name="distance_miles"
              min="5"
              max="100"
              step="5"
              value={@distance_miles}
              phx-debounce="200"
            />
            <output for="distance" class="filter-distance-value">{@distance_miles} mi</output>
          </form>
        </div>

        <div :if={@scope == :huddlz} class="filter-group">
          <span class="filter-label">Type</span>
          <div class="chip-group">
            <.chip
              patch={format_toggle_url("in_person", assigns)}
              active={@event_type_filter == "in_person"}
            >
              In person
            </.chip>
            <.chip
              patch={format_toggle_url("virtual", assigns)}
              active={@event_type_filter == "virtual"}
            >
              Virtual
            </.chip>
            <.chip
              patch={format_toggle_url("hybrid", assigns)}
              active={@event_type_filter == "hybrid"}
            >
              Hybrid
            </.chip>
          </div>
        </div>

        <div :if={@scope == :huddlz} class="filter-group">
          <span class="filter-label">When</span>
          <div class="chip-group">
            <.chip
              patch={date_toggle_url("upcoming", assigns)}
              active={@date_filter == "upcoming"}
            >
              All upcoming
            </.chip>
            <.chip
              patch={date_toggle_url("this_week", assigns)}
              active={@date_filter == "this_week"}
            >
              This week
            </.chip>
            <.chip
              patch={date_toggle_url("this_month", assigns)}
              active={@date_filter == "this_month"}
            >
              This month
            </.chip>
          </div>
        </div>

        <div :if={@scope == :huddlz} class="filter-group">
          <span class="filter-label">Sort</span>
          <div class="chip-group">
            <.chip patch={sort_toggle_url("soonest", assigns)} active={@sort == :soonest}>
              Soonest
            </.chip>
            <.chip patch={sort_toggle_url("newest", assigns)} active={@sort == :newest}>
              Newest
            </.chip>
          </div>
        </div>
      </div>

      <div id="discover-results" data-stale-on-patch>
        <%= if @results_loading? do %>
          <div class="discover-meta" aria-hidden="true">
            <span class="skel skel-line skel-count"></span>
          </div>
          <.card_skeleton_grid label={skeleton_label(@scope)} />
        <% else %>
          <div class="discover-meta">
            <span>{result_count_label(@page_info.total_count, @scope)}</span>
            <%= if any_filter_active?(assigns) and not results_empty?(assigns) do %>
              <span aria-hidden="true">·</span>
              <button type="button" phx-click="clear_filters" class="button-link">
                Clear filters
              </button>
            <% end %>
          </div>

          <%= if @scope == :huddlz do %>
            <%= if Enum.empty?(@huddls) do %>
              <.discover_empty {empty_state_copy(assigns)} clearable={any_filter_active?(assigns)} />
            <% else %>
              <div class="grid">
                <.huddl_card :for={{huddl, distance} <- @huddls} huddl={huddl} distance={distance} />
              </div>
              <.pagination
                :if={@page_info.total_pages > 1}
                id="discovery-pagination"
                current_page={@page_info.current_page}
                total_pages={@page_info.total_pages}
                page_path={&pagination_path(&1, assigns)}
              />
            <% end %>
          <% else %>
            <%= if @groups == [] do %>
              <.discover_empty {empty_state_copy(assigns)} clearable={any_filter_active?(assigns)} />
            <% else %>
              <div class="grid">
                <.group_card :for={group <- @groups} group={group} />
              </div>
              <.pagination
                :if={@page_info.total_pages > 1}
                id="discovery-pagination"
                current_page={@page_info.current_page}
                total_pages={@page_info.total_pages}
                page_path={&pagination_path(&1, assigns)}
              />
            <% end %>
          <% end %>
        <% end %>
      </div>
    </Layouts.app>
    """
  end

  attr :huddl, :map, required: true
  attr :distance, :float, default: nil

  defp huddl_card(assigns) do
    ~H"""
    <.card navigate={~p"/groups/#{@huddl.group.slug}/huddlz/#{@huddl.id}"}>
      <:cover>
        <%= if @huddl.display_image_url do %>
          <.cover_image
            id={"huddl-card-cover-#{@huddl.id}"}
            class="card-cover-img"
            image_url={@huddl.display_image_url}
          />
        <% else %>
          <.cover_fallback name={@huddl.group.name} />
        <% end %>
        <.date_stamp month={huddl_month(@huddl)} day={huddl_day(@huddl)} />
        <.card_tag variant={tag_variant(@huddl.event_type)}>
          {tag_label(@huddl.event_type)}
        </.card_tag>
      </:cover>
      <:body>
        <span :if={Map.has_key?(@huddl, :group) && @huddl.group} class="card-group">
          {@huddl.group.name}
        </span>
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

  attr :group, :map, required: true

  defp group_card(assigns) do
    ~H"""
    <.card navigate={~p"/groups/#{@group.slug}"}>
      <:cover>
        <.group_cover id={"discover-group-cover-#{@group.id}"} group={@group} />
      </:cover>
      <:body>
        <span :if={@group.location} class="card-group">{@group.location}</span>
        <h2 class="card-title">{@group.name}</h2>
        <div :if={member_count_label(@group)} class="card-meta">
          <span>{member_count_label(@group)}</span>
        </div>
      </:body>
    </.card>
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

  defp discover_h1(_, :hosting, _), do: "huddlz you're hosting"
  defp discover_h1(_, :attending, _), do: "huddlz you're attending"

  defp discover_h1(_, _, q) when is_binary(q) and q != "",
    do: "Results for “#{q}”"

  defp discover_h1(:groups, _, _), do: "Browse groups"
  defp discover_h1(:huddlz, _, _), do: "Browse huddlz"

  defp discover_subtitle(_, yours, _, _) when yours in [:hosting, :attending], do: nil

  defp discover_subtitle(:huddlz, _, q, location) do
    base =
      if is_binary(q) and q != "",
        do: "Showing huddlz that match your search",
        else: "Find a huddl worth showing up to. Tweak the filters to match what you're after"

    location_suffix = if location, do: " near #{location}", else: ""
    base <> location_suffix <> "."
  end

  defp discover_subtitle(:groups, _, q, _location) do
    if is_binary(q) and q != "" do
      "Groups matching your search."
    else
      "Communities organizing huddlz."
    end
  end

  defp result_count_label(count, :huddlz),
    do: "#{count} #{if count == 1, do: "huddl", else: "huddlz"}"

  defp result_count_label(count, :groups),
    do: "#{count} #{if count == 1, do: "group", else: "groups"}"

  defp format_distance(miles) when is_number(miles) and miles < 1, do: "< 1 mi"

  defp format_distance(miles) when is_number(miles) do
    rounded = Float.round(miles * 1.0, 1)
    if rounded == trunc(rounded), do: "#{trunc(rounded)} mi", else: "#{rounded} mi"
  end

  defp member_count_label(group) do
    case Map.get(group, :member_count) do
      1 -> "1 member"
      n when is_integer(n) and n > 0 -> "#{n} members"
      _ -> nil
    end
  end

  defp chip_path(target_scope, assigns) do
    cleared? = location_explicitly_cleared?(assigns)

    target_yours = if target_scope == :groups, do: :all, else: assigns.yours

    params =
      assigns
      |> form_params_from_assigns()
      |> current_filter_params(cleared?)
      |> put_yours(target_yours)
      |> put_scope(target_scope)

    case params do
      [] -> ~p"/discover"
      params -> ~p"/discover?#{params}"
    end
  end

  defp view_all_path(yours, assigns) do
    cleared? = location_explicitly_cleared?(assigns)

    params =
      assigns
      |> form_params_from_assigns()
      |> current_filter_params(cleared?)
      |> put_yours(yours)
      |> put_scope(assigns.scope)

    case params do
      [] -> ~p"/discover"
      params -> ~p"/discover?#{params}"
    end
  end

  defp location_explicitly_cleared?(assigns) do
    not assigns.location_active and
      not is_nil(assigns.default_location_lat) and
      not is_nil(assigns.default_location_lng)
  end

  defp form_params_from_assigns(%Phoenix.LiveView.Socket{assigns: assigns}),
    do: form_params_from_assigns(assigns)

  defp form_params_from_assigns(assigns) do
    base = %{
      "query" => assigns.search_query,
      "event_type" => assigns.event_type_filter,
      "date_filter" => assigns.date_filter,
      "sort" => Atom.to_string(assigns.sort)
    }

    if assigns.location_active do
      Map.merge(base, %{
        "location" => assigns.location_text,
        "lat" => Float.to_string(assigns.location_lat),
        "lng" => Float.to_string(assigns.location_lng),
        "time_zone" => assigns.location_time_zone,
        "distance_miles" => Integer.to_string(assigns.distance_miles)
      })
    else
      base
    end
  end

  defp any_filter_active?(assigns) do
    not is_nil(assigns.search_query) or not is_nil(assigns.event_type_filter) or
      assigns.date_filter != "upcoming" or assigns.location_active or assigns.sort != :soonest
  end

  # Only mark direct public discovery responses noindex after a search succeeds
  # with zero total matches under a narrowing filter for the active scope.
  # Loading defaults, failed queries, authenticated views, sort-only variants,
  # and ordinary unfiltered discovery stay clear.
  defp noindex_empty_discovery?(assigns) do
    not assigns.results_loading? and
      assigns.search_succeeded? and
      is_nil(assigns.current_user) and
      assigns.yours == :all and
      narrowing_filter_active?(assigns) and
      results_empty?(assigns) and
      assigns.page_info.total_count == 0
  end

  defp narrowing_filter_active?(%{scope: :groups} = assigns) do
    not is_nil(assigns.search_query) or assigns.location_active
  end

  defp narrowing_filter_active?(%{scope: :huddlz} = assigns) do
    not is_nil(assigns.search_query) or not is_nil(assigns.event_type_filter) or
      assigns.date_filter in ["this_week", "this_month", "past"] or assigns.location_active
  end

  # The empty state carries its own "Clear filters" action, so the meta line
  # drops its link whenever there is nothing to list.
  defp results_empty?(%{huddls: [], groups: []}), do: true
  defp results_empty?(_), do: false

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

  defp valid_time_zone(time_zone) do
    if TimeZone.canonical?(time_zone), do: time_zone
  end
end
