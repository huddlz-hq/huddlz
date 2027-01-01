defmodule HuddlzWeb.Api.GoingCountsTest do
  @moduledoc """
  `going_count` and `spots_left` come with every huddl a caller can see, and
  tell them nothing about a huddl they can't see.
  """

  use HuddlzWeb.ApiCase, async: true

  alias Huddlz.Communities

  @fields ~w(going_count spots_left)

  setup do
    owner = generate(user())
    group = generate(group(actor: owner, is_public: true))
    huddl = generate(huddl(group_id: group.id, actor: owner, max_attendees: 3))

    %{owner: owner, group: group, huddl: huddl}
  end

  test "an RSVP and its cancellation answer with the new numbers", %{conn: conn, huddl: huddl} do
    conn = authenticated_conn(conn, generate(user()))

    assert %{"going_count" => 2, "spots_left" => 1, "at_capacity" => false} =
             change_attendance(conn, huddl, "rsvp")

    assert %{"going_count" => 1, "spots_left" => 2, "at_capacity" => false} =
             change_attendance(conn, huddl, "cancel_rsvp")

    mutation = ~s|mutation { rsvpToHuddl(id: "#{huddl.id}") { result { goingCount spotsLeft } } }|

    assert %{"data" => %{"rsvpToHuddl" => %{"result" => %{"goingCount" => 2, "spotsLeft" => 1}}}} =
             conn |> gql_post(mutation) |> json_response(200)
  end

  test "whoever takes the last spot is told the huddl is full", %{conn: conn, huddl: huddl} do
    Communities.rsvp_huddl!(huddl, actor: generate(user()))

    assert %{"going_count" => 3, "spots_left" => 0, "at_capacity" => true} =
             conn |> authenticated_conn(generate(user())) |> change_attendance(huddl, "rsvp")
  end

  test "spots left never go below zero", %{conn: conn, huddl: huddl} do
    Communities.rsvp_huddl!(huddl, actor: generate(user()))
    Ash.Seed.update!(huddl, %{max_attendees: 1})

    assert %{"going_count" => 2, "spots_left" => 0, "at_capacity" => true} =
             attributes(conn, "/api/json/huddlz/#{huddl.id}")
  end

  test "a huddl the caller can't see keeps its numbers to itself", context do
    %{conn: conn, owner: owner, group: group, huddl: huddl} = context
    Communities.update_huddl!(huddl, %{is_private: true}, actor: owner)
    draft = generate(huddl(group_id: group.id, actor: owner, draft: true))

    for caller <- [conn, authenticated_conn(conn, generate(user()))],
        id <- [huddl.id, draft.id] do
      assert caller |> get("/api/json/huddlz/#{id}") |> json_response(404)
      query = ~s|{ getHuddl(id: "#{id}") { goingCount spotsLeft } }|
      assert %{"data" => %{"getHuddl" => nil}} = caller |> gql_post(query) |> json_response(200)

      assert %{"data" => []} =
               caller |> get("/api/json/huddlz?date_filter=all") |> json_response(200)
    end

    assert %{"going_count" => 1} =
             conn |> authenticated_conn(owner) |> attributes("/api/json/huddlz/#{huddl.id}")
  end

  test "a listing can't be ordered or filtered by them", %{conn: conn} do
    for field <- @fields do
      assert %{"errors" => [%{"code" => "invalid_sort"}]} =
               conn |> get("/api/json/huddlz?date_filter=all&sort=#{field}") |> json_response(400)

      assert %{"errors" => [%{"source" => %{"parameter" => "filter"}}]} =
               conn
               |> get("/api/json/huddlz?date_filter=all&filter[#{field}][gt]=0")
               |> json_response(400)
    end

    query = """
    {
      order: __type(name: "HuddlSortField") { enumValues { name } }
      filter: __type(name: "HuddlFilterInput") { inputFields { name } }
    }
    """

    data = conn |> gql_post(query) |> json_response(200) |> Map.fetch!("data")
    orderings = Enum.map(data["order"]["enumValues"], & &1["name"])
    filters = Enum.map(data["filter"]["inputFields"], & &1["name"])

    assert "AT_CAPACITY" in orderings
    assert "atCapacity" in filters
    for name <- ~w(GOING_COUNT SPOTS_LEFT), do: refute(name in orderings)
    for name <- ~w(goingCount spotsLeft), do: refute(name in filters)
  end

  test "a longer listing takes no more queries", %{conn: conn, owner: owner, group: group} do
    searches = [
      fn -> conn |> get("/api/json/huddlz?date_filter=all") |> json_response(200) end,
      fn ->
        query = "{ searchHuddlz { results { goingCount spotsLeft atCapacity } } }"
        conn |> gql_post(query) |> json_response(200)
      end
    ]

    one = Enum.map(searches, &count_queries/1)
    for _ <- 1..4, do: generate(huddl(group_id: group.id, actor: owner, max_attendees: 5))

    assert Enum.map(searches, &count_queries/1) == one

    assert %{"data" => listed} =
             conn |> get("/api/json/huddlz?date_filter=all") |> json_response(200)

    assert Enum.map(listed, & &1["attributes"]["going_count"]) == [1, 1, 1, 1, 1]
  end

  defp change_attendance(conn, huddl, action) do
    body = %{"data" => %{"type" => "huddl", "id" => huddl.id, "attributes" => %{}}}

    conn
    |> put_req_header("content-type", "application/vnd.api+json")
    |> patch("/api/json/huddlz/#{huddl.id}/#{action}", body)
    |> json_response(200)
    |> get_in(["data", "attributes"])
  end

  defp attributes(conn, path),
    do: conn |> get(path) |> json_response(200) |> get_in(["data", "attributes"])

  defp count_queries(run) do
    handler = {__MODULE__, make_ref()}
    counter = :counters.new(1, [])
    :telemetry.attach(handler, [:huddlz, :repo, :query], &__MODULE__.count/4, {self(), counter})
    run.()
    :telemetry.detach(handler)
    :counters.get(counter, 1)
  end

  # GraphQL may read in a process of its own.
  def count(_event, _measurements, _metadata, {test, counter}) do
    if test in [self() | Process.get(:"$callers", [])], do: :counters.add(counter, 1, 1)
  end
end
