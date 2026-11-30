defmodule HuddlzWeb.ApiBearerOnlyTest do
  @moduledoc """
  The JSON API, GraphQL and MCP act for a person only when the request
  carries that person's bearer credential. A browser sign-in is not one,
  however the path is spelled and whatever the request says it accepts.
  """

  use HuddlzWeb.ApiCase, async: true

  require Ash.Query

  alias Huddlz.Communities.GroupMember
  alias Huddlz.Test.Helpers.Authentication

  # A full URL keeps a doubled leading slash in the path instead of reading
  # it as a host.
  @origin "http://www.example.com"

  @accept_headers [nil, "*/*", "text/html,application/json;q=0.9,*/*;q=0.8"]

  setup do
    owner = generate(user())
    person = generate(user())
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))

    %{person: person, group: group}
  end

  describe "a signed-in browser with no Authorization header" do
    for path <- ["/mcp", "//mcp", "/mcp/", "/%6Dcp"], accept <- @accept_headers do
      test "is told to connect an agent at #{path}, accepting #{inspect(accept)}",
           %{person: person, group: group} do
        conn =
          person
          |> signed_in_browser(unquote(accept))
          |> json_post(unquote(path), %{
            jsonrpc: "2.0",
            id: 1,
            method: "tools/call",
            params: %{
              name: "join_group",
              arguments: %{input: %{slug: group.slug, confirmed: true}}
            }
          })

        assert %{"error" => "Authentication required" <> _} = json_response(conn, 401)
        refute member?(person, group)
      end
    end

    for path <- ["/gql", "//gql", "/gql//", "/%67ql"], accept <- @accept_headers do
      test "is nobody to GraphQL at #{path}, accepting #{inspect(accept)}",
           %{person: person, group: group} do
        join!(person, group)
        query = %{query: "{ viewerMemberships { id } }"}

        signed_out = build_conn() |> accepting(unquote(accept)) |> json_post(unquote(path), query)
        conn = person |> signed_in_browser(unquote(accept)) |> json_post(unquote(path), query)

        assert conn.status == 200
        assert conn.resp_body == signed_out.resp_body
        refute conn.resp_body =~ membership_id(person, group)
      end
    end

    for path <- [
          "/api/json/group_members/join",
          "//api/json/group_members/join",
          "/api//json/group_members/join"
        ],
        accept <- @accept_headers do
      test "cannot join a group through #{path}, accepting #{inspect(accept)}",
           %{person: person, group: group} do
        join = fn conn ->
          conn
          |> put_req_header("content-type", "application/vnd.api+json")
          |> post(@origin <> unquote(path), %{
            "data" => %{"type" => "group_member", "attributes" => %{"group_id" => group.id}}
          })
        end

        signed_out = build_conn() |> accepting(unquote(accept)) |> join.()
        conn = person |> signed_in_browser(unquote(accept)) |> join.()

        assert conn.status == signed_out.status, "got #{conn.status}: #{conn.resp_body}"
        refute conn.status in 200..299
        refute member?(person, group)
      end
    end

    for path <- ["/api/auth/me", "//api/auth/me", "/api//auth/me", "/%61pi/auth/me"],
        accept <- @accept_headers do
      test "has no account at #{path}, accepting #{inspect(accept)}", %{person: person} do
        conn = person |> signed_in_browser(unquote(accept)) |> get(@origin <> unquote(path))

        assert json_response(conn, 401) == %{"error" => "Authentication required"}
      end
    end

    test "cannot mint an API key", %{person: person} do
      conn =
        person
        |> signed_in_browser(nil)
        |> json_post("//api/auth/api_keys", %{
          name: "Laptop",
          expires_at: DateTime.add(DateTime.utc_now(), 86_400)
        })

      assert json_response(conn, 401) == %{"error" => "Authentication required"}

      assert [] ==
               Huddlz.Accounts.ApiKey
               |> Ash.Query.filter(user_id == ^person.id)
               |> Ash.read!(authorize?: false)
    end
  end

  describe "a person identified before the router, with no Authorization header" do
    test "has no account on the JSON API", %{conn: conn, person: person} do
      conn = conn |> assign(:current_user, person) |> get("/api/auth/me")

      assert json_response(conn, 401) == %{"error" => "Authentication required"}
    end

    test "is nobody to GraphQL", %{conn: conn, person: person, group: group} do
      join!(person, group)

      conn =
        conn
        |> assign(:current_user, person)
        |> gql_post("{ viewerMemberships { id } }")

      refute response(conn, 200) =~ membership_id(person, group)
    end

    test "is told to connect an agent", %{conn: conn, person: person} do
      conn =
        conn
        |> assign(:current_user, person)
        |> json_post("/mcp", %{jsonrpc: "2.0", id: 1, method: "tools/list", params: %{}})

      assert %{"error" => "Authentication required" <> _} = json_response(conn, 401)
    end
  end

  test "a bearer credential still wins over a browser sign-in on the same request",
       %{conn: conn, person: person} do
    someone_else = generate(user())

    conn =
      conn
      |> Authentication.login(someone_else)
      |> authenticated_conn(person)
      |> get(@origin <> "//api/auth/me")

    assert %{"user" => %{"id" => id}} = json_response(conn, 200)
    assert id == person.id
  end

  defp signed_in_browser(person, accept) do
    build_conn() |> Authentication.login(person) |> accepting(accept)
  end

  defp accepting(conn, nil), do: conn
  defp accepting(conn, accept), do: put_req_header(conn, "accept", accept)

  defp json_post(conn, path, body) do
    conn
    |> put_req_header("content-type", "application/json")
    |> post(@origin <> path, Jason.encode!(body))
  end

  defp join!(person, group) do
    GroupMember
    |> Ash.Changeset.for_create(:join_group, %{group_id: group.id}, actor: person)
    |> Ash.create!()
  end

  defp member?(person, group), do: membership(person, group) != nil

  defp membership_id(person, group), do: membership(person, group).id

  defp membership(person, group) do
    GroupMember
    |> Ash.Query.filter(group_id == ^group.id and user_id == ^person.id)
    |> Ash.read_one!(authorize?: false)
  end
end
