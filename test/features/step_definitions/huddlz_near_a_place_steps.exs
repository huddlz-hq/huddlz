defmodule HuddlzNearAPlaceSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Huddlz.Generator
  import Huddlz.Test.Helpers.Authentication, only: [login: 2]
  import HuddlzWeb.ApiCase, only: [gql_post: 3]
  import Phoenix.ConnTest, only: [dispatch: 5, json_response: 2]
  import Phoenix.LiveViewTest, only: [element: 3, render: 1]

  import PhoenixTest,
    only: [assert_has: 3, click_link: 2, fill_in: 3, refute_has: 3, submit: 1, visit: 2]

  @places %{
    "Austin" => {30.2672, -97.7431, "America/Chicago"},
    "Marfa" => {30.3095, -104.0206, "America/Chicago"},
    "New York" => {40.7128, -74.006, "America/New_York"},
    "Newark" => {40.7357, -74.1724, "America/New_York"},
    "Yonkers" => {40.9312, -73.8988, "America/New_York"}
  }

  @types %{"in person" => :in_person, "hybrid" => :hybrid, "virtual" => :virtual}

  step "a group based in New York is hosting these huddlz:", context do
    host = generate(user())
    {latitude, longitude, time_zone} = @places["New York"]

    group =
      generate(
        group(
          is_public: true,
          location: "New York, NY",
          latitude: latitude,
          longitude: longitude,
          time_zone: time_zone,
          actor: host
        )
      )

    for row <- context.datatable.maps, do: host_huddl(group, host, row)

    context
  end

  step "I organize one group", context do
    organizer = generate(user())
    generate(group(actor: organizer))
    sign_in(context, organizer)
  end

  step "I do not organize any groups", context do
    sign_in(context, generate(user()))
  end

  step "I look for huddlz near {word}", %{args: [place]} = context do
    search_near(context, place)
  end

  step "I look for huddlz near New York", context do
    search_near(context, "New York")
  end

  step "I look for {string} huddlz near Marfa", %{args: [type]} = context do
    search_near(context, "Marfa", event_type: @types[type])
  end

  step "I look for {string} huddlz about {string} near Marfa",
       %{args: [type, words]} = context do
    search_near(context, "Marfa", event_type: @types[type], q: words)
  end

  step "I look for huddlz anywhere", context do
    Map.put(context, :session, visit(context[:session] || context.conn, "/discover"))
  end

  step "I search from the top of the page for {string}", %{args: [words]} = context do
    Map.update!(context, :session, &(&1 |> fill_in("Search huddlz", with: words) |> submit()))
  end

  step "I sort huddlz by {string}", %{args: [sort]} = context do
    Map.update!(context, :session, &click_link(&1, sort))
  end

  step "I cannot sort huddlz by {string}", %{args: [sort]} = context do
    assert_has(context.session, "a", text: "Soonest")
    refute_has(context.session, "a", text: sort)
    context
  end

  step "huddlz are listed in this order:", context do
    expected = Enum.map(context.datatable.maps, & &1["title"])
    page = render(context.session.view)

    # Every title is on the page once, so where each one starts gives the order.
    positions = Enum.map(expected, &(page |> :binary.match(&1) |> elem(0)))
    assert positions == Enum.sort(positions)
    context
  end

  step "a client asks {string} for huddlz near New York, nearest first",
       %{args: [api]} = context do
    Map.put(context, :api_listing, nearest_first(api, context.conn, "New York", 25))
  end

  step "a client asks {string} for huddlz at any distance from Marfa, nearest first",
       %{args: [api]} = context do
    Map.put(context, :api_listing, nearest_first(api, context.conn, "Marfa", nil))
  end

  step "the first huddl the API lists is {string}", %{args: [title]} = context do
    assert [{^title, _miles} | _] = context.api_listing
    context
  end

  step "the API lists huddlz with these distances:", context do
    assert Enum.map(context.api_listing, fn {title, miles} ->
             %{"title" => title, "miles" => if(miles, do: "#{round(miles)}", else: "")}
           end) == context.datatable.maps

    context
  end

  step "{string} is listed with its distance", %{args: [title]} = context do
    assert listing(context, title) =~ ~r/\d mi\b/
    context
  end

  step "{string} is listed without a distance", %{args: [title]} = context do
    refute listing(context, title) =~ ~r/\d mi\b/
    context
  end

  defp sign_in(context, user), do: Map.update!(context, :conn, &login(&1, user))

  defp nearest_first("JSON:API", conn, place, distance) do
    {latitude, longitude, _time_zone} = @places[place]

    params = %{
      "date_filter" => "upcoming",
      "search_latitude" => latitude,
      "search_longitude" => longitude,
      "distance_miles" => distance,
      "sort" => "distance_miles",
      "fields" => %{"huddl" => "title,distance_miles"}
    }

    conn
    |> dispatch(HuddlzWeb.Endpoint, :get, "/api/json/huddlz", params)
    |> json_response(200)
    |> Map.fetch!("data")
    |> Enum.map(&{&1["attributes"]["title"], &1["attributes"]["distance_miles"]})
  end

  defp nearest_first("GraphQL", conn, place, distance) do
    {latitude, longitude, _time_zone} = @places[place]

    query = """
    query ($lat: Float, $lng: Float, $miles: Int) {
      searchHuddlz(
        searchLatitude: $lat
        searchLongitude: $lng
        distanceMiles: $miles
        sort: [{field: DISTANCE_MILES}]
      ) {
        results { title distanceMiles }
      }
    }
    """

    conn
    |> gql_post(query, %{lat: latitude, lng: longitude, miles: distance})
    |> json_response(200)
    |> get_in(["data", "searchHuddlz", "results"])
    |> Enum.map(&{&1["title"], &1["distanceMiles"]})
  end

  defp listing(context, title), do: context.session.view |> element("a", title) |> render()

  # A virtual huddl is stored at its group's home location, as the app does.
  defp host_huddl(group, host, row) do
    {latitude, longitude, time_zone} = Map.get(@places, row["place"], @places["New York"])
    type = Map.fetch!(@types, row["type"])
    starts_at = DateTime.add(DateTime.utc_now(), String.to_integer(row["starts in days"]), :day)

    generate(
      huddl_at_location(
        group_id: group.id,
        creator_id: host.id,
        title: row["title"],
        event_type: type,
        starts_at: starts_at,
        ends_at: DateTime.add(starts_at, 2, :hour),
        physical_location: if(type != :virtual, do: row["place"]),
        virtual_link: if(type != :in_person, do: "https://example.com/call"),
        latitude: latitude,
        longitude: longitude,
        time_zone: time_zone
      )
    )
  end

  defp search_near(context, place, filters \\ []) do
    {latitude, longitude, time_zone} = Map.fetch!(@places, place)

    query =
      URI.encode_query(
        [location: place, lat: latitude, lng: longitude, time_zone: time_zone] ++ filters
      )

    Map.put(context, :session, visit(context[:session] || context.conn, "/discover?#{query}"))
  end
end
