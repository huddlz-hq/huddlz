defmodule HuddlzWeb.Api.GoingCountsTest do
  @moduledoc """
  `going_count` and `spots_left` come with every huddl a caller can see, and
  tell them nothing about a huddl they can't see.
  """

  use HuddlzWeb.ApiCase, async: true

  alias Huddlz.Communities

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

  for api <- ["JSON:API", "GraphQL"] do
    test "a new limit answers with the new numbers through #{api}", context do
      %{conn: conn, owner: owner, huddl: huddl} = context
      for _ <- 1..2, do: Communities.rsvp_huddl!(huddl, actor: generate(user()))
      Communities.join_waitlist_huddl!(huddl, actor: generate(user()))
      conn = authenticated_conn(conn, owner)

      # The first one lets in the person on the waitlist.
      for {limit, spots_left, full} <- [
            {4, 0, true},
            {nil, nil, false},
            {4, 0, true},
            {6, 2, false}
          ] do
        assert %{"going_count" => 4, "spots_left" => ^spots_left, "at_capacity" => ^full} =
                 change_limit(unquote(api), conn, huddl, limit)
      end
    end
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

    for caller <- [conn, authenticated_conn(conn, generate(user()))] do
      for id <- [huddl.id, draft.id] do
        assert caller |> get("/api/json/huddlz/#{id}") |> json_response(404)
        query = ~s|{ getHuddl(id: "#{id}") { goingCount spotsLeft } }|
        assert %{"data" => %{"getHuddl" => nil}} = caller |> gql_post(query) |> json_response(200)
      end

      for {_api, list} <- listings(caller), do: assert(list.() == [])
    end

    assert %{"going_count" => 1} =
             conn |> authenticated_conn(owner) |> attributes("/api/json/huddlz/#{huddl.id}")
  end

  test "a longer listing takes no more queries", %{conn: conn, owner: owner, group: group} do
    counts = fn -> for {api, list} <- listings(conn), do: {api, count_queries(list)} end

    assert [{"JSON:API", {[1], json}}, {"GraphQL", {[1], graphql}}] = counts.()
    for _ <- 1..2, do: generate(huddl(group_id: group.id, actor: owner))
    assert [{"JSON:API", {[1, 1, 1], ^json}}, {"GraphQL", {[1, 1, 1], ^graphql}}] = counts.()
  end

  defp change_attendance(conn, huddl, action), do: patch_huddl(conn, "#{huddl.id}/#{action}", %{})

  defp change_limit("JSON:API", conn, huddl, limit),
    do: patch_huddl(conn, huddl.id, %{max_attendees: limit})

  defp change_limit("GraphQL", conn, huddl, limit) do
    mutation = """
    mutation ($id: ID!, $limit: Int) {
      updateHuddl(id: $id, input: {maxAttendees: $limit}) {
        result { going_count: goingCount spots_left: spotsLeft at_capacity: atCapacity }
      }
    }
    """

    conn
    |> gql_post(mutation, %{id: huddl.id, limit: limit})
    |> json_response(200)
    |> get_in(["data", "updateHuddl", "result"])
  end

  defp patch_huddl(conn, path, attributes) do
    body = %{"data" => %{"type" => "huddl", "attributes" => attributes}}

    conn
    |> put_req_header("content-type", "application/vnd.api+json")
    |> patch("/api/json/huddlz/#{path}", body)
    |> json_response(200)
    |> get_in(["data", "attributes"])
  end

  defp attributes(conn, path),
    do: conn |> get(path) |> json_response(200) |> get_in(["data", "attributes"])

  # How many are going to each huddl listed.
  defp listings(conn) do
    [
      {"JSON:API",
       fn ->
         %{"data" => huddlz} =
           conn |> get("/api/json/huddlz?date_filter=all") |> json_response(200)

         Enum.map(huddlz, & &1["attributes"]["going_count"])
       end},
      {"GraphQL",
       fn ->
         query = ~s|{ searchHuddlz(dateFilter: "all") { results { goingCount spotsLeft } } }|

         %{"data" => %{"searchHuddlz" => %{"results" => huddlz}}} =
           conn |> gql_post(query) |> json_response(200)

         Enum.map(huddlz, & &1["goingCount"])
       end}
    ]
  end

  defp count_queries(run) do
    handler = {__MODULE__, make_ref()}
    counter = :counters.new(1, [])
    :telemetry.attach(handler, [:huddlz, :repo, :query], &__MODULE__.count/4, {self(), counter})
    result = run.()
    :telemetry.detach(handler)
    {result, :counters.get(counter, 1)}
  end

  # GraphQL may read in a process of its own.
  def count(_event, _measurements, _metadata, {test, counter}) do
    if test in [self() | Process.get(:"$callers", [])], do: :counters.add(counter, 1, 1)
  end
end
