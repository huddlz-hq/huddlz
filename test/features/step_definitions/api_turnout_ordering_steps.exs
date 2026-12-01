defmodule ApiTurnoutOrderingSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Huddlz.Generator
  import HuddlzWeb.ApiCase, only: [authenticated_conn: 2, gql_post: 3]
  import Phoenix.ConnTest, only: [build_conn: 0, json_response: 2]

  require Ash.Query

  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.Group

  step "these huddlz in {string} have ended with recorded turnout:",
       %{args: [group_name]} = context do
    group = Group |> Ash.Query.filter(name == ^group_name) |> Ash.read_one!(authorize?: false)
    owner = Ash.get!(User, group.owner_id, authorize?: false)

    for row <- context.datatable.maps do
      starts_at =
        DateTime.add(DateTime.utc_now(), -String.to_integer(row["ended days ago"]), :day)

      huddl =
        generate(
          past_huddl(
            title: row["title"],
            group_id: group.id,
            creator_id: owner.id,
            is_private: false,
            starts_at: starts_at,
            ends_at: DateTime.add(starts_at, 2, :hour)
          )
        )

      in_room = String.to_integer(row["in the room"])
      Communities.record_turnout!(huddl, %{in_room: in_room}, actor: owner)
    end

    context
  end

  step "a visitor lists past huddlz on {string} ordered by turnout", %{args: [api]} = context do
    Map.merge(context, %{turnout_api: api, turnout_response: by_turnout(api, build_conn())})
  end

  step "{string} lists past huddlz on {string} ordered by turnout",
       %{args: [email, api]} = context do
    viewer = User |> Ash.Query.filter(email == ^email) |> Ash.read_one!(authorize?: false)
    conn = authenticated_conn(build_conn(), viewer)
    Map.merge(context, %{turnout_api: api, turnout_response: by_turnout(api, conn)})
  end

  step "the API refuses the ordering", context do
    case context.turnout_api do
      "JSON:API" ->
        response = json_response(context.turnout_response, 400)
        assert Enum.any?(response["errors"], &(&1["source"]["parameter"] == "sort"))
        refute Map.has_key?(response, "data")

      "GraphQL" ->
        response = json_response(context.turnout_response, 200)
        assert [_ | _] = response["errors"]
        assert is_nil(response["data"])
    end

    context
  end

  step "a visitor looks up the available GraphQL filters for huddlz", context do
    query = ~s|{ __type(name: "HuddlFilterInput") { inputFields { name } } }|
    response = build_conn() |> gql_post(query, %{}) |> json_response(200)
    fields = get_in(response, ["data", "__type", "inputFields"])
    Map.put(context, :huddl_filters, Enum.map(fields, & &1["name"]))
  end

  step "they can filter by title", context do
    assert "title" in context.huddl_filters
    context
  end

  step "recorded turnout is absent from the available filters", context do
    refute "turnoutInRoom" in context.huddl_filters
    context
  end

  step "a visitor pages through past huddlz on {string}", %{args: [api]} = context do
    Map.put(context, :turnout_listing, page_through(api, build_conn()))
  end

  step "the huddlz are listed in this order:", context do
    assert Enum.map(context.turnout_listing, & &1.title) ==
             Enum.map(context.datatable.maps, & &1["title"])

    context
  end

  step "no page of the listing carries a turnout", context do
    entries = Enum.filter(context.turnout_listing, &is_binary(&1.cursor))
    assert entries != []

    for entry <- entries do
      assert entry.cursor |> Base.decode64!() |> Jason.decode!() == [entry.starts_at, entry.id]
    end

    context
  end

  defp by_turnout("JSON:API", conn) do
    path = "/api/json/huddlz?date_filter=past&sort=turnout_in_room"
    Phoenix.ConnTest.dispatch(conn, HuddlzWeb.Endpoint, :get, path, nil)
  end

  defp by_turnout("GraphQL", conn) do
    query = """
    { searchHuddlz(dateFilter: "past", sort: [{field: TURNOUT_IN_ROOM}]) { results { title } } }
    """

    gql_post(conn, query, %{})
  end

  # One huddl per page, so every huddl's place in the listing comes with the
  # cursor a caller would be handed to fetch the next one.
  defp page_through("JSON:API", conn) do
    json_pages(conn, "/api/json/huddlz?date_filter=past&page[limit]=1", [])
  end

  defp page_through("GraphQL", conn), do: gql_pages(conn, nil, [])

  defp json_pages(conn, path, seen) do
    response =
      conn
      |> Phoenix.ConnTest.dispatch(HuddlzWeb.Endpoint, :get, path, nil)
      |> json_response(200)

    case {response["data"], response["links"]["next"]} do
      {[huddl], next} when is_binary(next) ->
        %URI{path: next_path, query: query} = URI.parse(next)
        cursor = URI.decode_query(query)["page[after]"]

        entry = %{
          title: huddl["attributes"]["title"],
          starts_at: huddl["attributes"]["starts_at"],
          id: huddl["id"],
          cursor: cursor
        }

        json_pages(conn, next_path <> "?" <> query, [entry | seen])

      {[huddl], nil} ->
        Enum.reverse([%{title: huddl["attributes"]["title"], cursor: nil} | seen])

      {[], _next} ->
        Enum.reverse(seen)
    end
  end

  @gql_page """
  query($after: String) {
    searchHuddlz(
      dateFilter: "past"
      first: 1
      after: $after
    ) {
      results { id title startsAt }
      endKeyset
    }
  }
  """

  defp gql_pages(conn, cursor, seen) do
    response = conn |> gql_post(@gql_page, %{"after" => cursor}) |> json_response(200)
    assert response["errors"] in [nil, []]

    case response["data"]["searchHuddlz"] do
      %{"results" => [huddl], "endKeyset" => next} ->
        gql_pages(conn, next, [
          %{title: huddl["title"], starts_at: huddl["startsAt"], id: huddl["id"], cursor: next}
          | seen
        ])

      %{"results" => []} ->
        Enum.reverse(seen)
    end
  end
end
