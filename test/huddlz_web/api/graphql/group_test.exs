defmodule HuddlzWeb.Api.Graphql.GroupTest do
  use HuddlzWeb.ApiCase, async: true

  describe "listGroups query" do
    test "lists public groups", %{conn: conn} do
      owner = generate(user())
      g = generate(group(owner_id: owner.id, is_public: true, actor: owner))

      conn = gql_post(conn, "{ listGroups { results { id } } }")

      assert %{"data" => %{"listGroups" => %{"results" => results}}} =
               json_response(conn, 200)

      ids = Enum.map(results, & &1["id"])
      assert g.id in ids
    end
  end

  describe "a group name with a link in it" do
    test "is refused with nothing but a message to show", %{conn: conn} do
      owner = generate(user())
      group = generate(group(owner_id: owner.id, actor: owner))

      response =
        conn
        |> authenticated_conn(owner)
        |> gql_post("""
        mutation {
          updateGroup(id: "#{group.id}", input: {name: "Win at example.com"}) {
            result { name }
            errors { message fields vars }
          }
        }
        """)
        |> json_response(200)

      assert %{"data" => %{"updateGroup" => %{"result" => nil, "errors" => [error]}}} = response
      assert error["message"] == "Leave links and web addresses out of the name."
      assert error["fields"] == ["name"]
      assert error["vars"] in [%{}, "{}"]
    end
  end

  describe "searchGroups query" do
    test "accepts location and distance arguments", %{conn: conn} do
      owner = generate(user())
      nearby = generate(group(latitude: 30.2672, longitude: -97.7431, actor: owner))
      generate(group(latitude: 29.7604, longitude: -95.3698, actor: owner))

      conn =
        gql_post(conn, """
        { searchGroups(searchLatitude: 30.2672, searchLongitude: -97.7431, distanceMiles: 25) {
          results { id }
        } }
        """)

      assert %{"data" => %{"searchGroups" => %{"results" => [%{"id" => id}]}}} =
               json_response(conn, 200)

      assert id == nearby.id
    end

    test "matches groups by name via trigram search", %{conn: conn} do
      owner = generate(user())

      target =
        generate(
          group(
            owner_id: owner.id,
            is_public: true,
            actor: owner,
            name: "Elixir Developers"
          )
        )

      conn = gql_post(conn, ~s|{ searchGroups(search: "Elixir") { results { id } } }|)

      assert %{"data" => %{"searchGroups" => %{"results" => results}}} =
               json_response(conn, 200)

      ids = Enum.map(results, & &1["id"])
      assert target.id in ids
    end
  end

  describe "getGroup query" do
    test "returns the group by slug", %{conn: conn} do
      owner = generate(user())
      g = generate(group(owner_id: owner.id, is_public: true, actor: owner))

      conn = gql_post(conn, ~s|{ getGroup(slug: "#{g.slug}") { id slug } }|)

      assert %{"data" => %{"getGroup" => %{"id" => id}}} = json_response(conn, 200)
      assert id == g.id
    end
  end

  describe "viewerGroups query" do
    test "returns groups the actor owns or has joined (default :all)", %{conn: conn} do
      member = generate(user())
      stranger = generate(user())

      owned = generate(group(name: "GraphQL owned by member", actor: member, is_public: true))

      joined =
        generate(group(name: "GraphQL joined by member", actor: stranger, is_public: true))

      generate(group_member(group_id: joined.id, user_id: member.id, actor: stranger))

      conn =
        conn
        |> authenticated_conn(member)
        |> gql_post("{ viewerGroups { results { id name } } }")

      assert %{"data" => %{"viewerGroups" => %{"results" => results}}} =
               json_response(conn, 200)

      ids = Enum.map(results, & &1["id"])
      assert owned.id in ids
      assert joined.id in ids
    end

    test "relationship: \"hosting\" returns only owned groups", %{conn: conn} do
      member = generate(user())
      stranger = generate(user())

      owned = generate(group(name: "Owned", actor: member, is_public: true))
      joined = generate(group(name: "Joined", actor: stranger, is_public: true))
      generate(group_member(group_id: joined.id, user_id: member.id, actor: stranger))

      conn =
        conn
        |> authenticated_conn(member)
        |> gql_post(~s|{ viewerGroups(relationship: "hosting") { results { id } } }|)

      assert %{"data" => %{"viewerGroups" => %{"results" => results}}} = json_response(conn, 200)

      ids = Enum.map(results, & &1["id"])
      assert owned.id in ids
      refute joined.id in ids
    end

    test "relationship: \"joined\" returns only joined-but-not-owned groups", %{conn: conn} do
      member = generate(user())
      stranger = generate(user())

      owned = generate(group(name: "Owned", actor: member, is_public: true))
      joined = generate(group(name: "Joined", actor: stranger, is_public: true))
      generate(group_member(group_id: joined.id, user_id: member.id, actor: stranger))

      conn =
        conn
        |> authenticated_conn(member)
        |> gql_post(~s|{ viewerGroups(relationship: "joined") { results { id } } }|)

      assert %{"data" => %{"viewerGroups" => %{"results" => results}}} = json_response(conn, 200)

      ids = Enum.map(results, & &1["id"])
      assert joined.id in ids
      refute owned.id in ids
    end

    test "returns empty list for an unrelated user", %{conn: conn} do
      lonely = generate(user())

      conn =
        conn
        |> authenticated_conn(lonely)
        |> gql_post("{ viewerGroups { results { id } } }")

      assert %{"data" => %{"viewerGroups" => %{"results" => []}}} = json_response(conn, 200)
    end
  end

  describe "createGroup mutation" do
    @create_group """
    mutation CreateGroup($input: CreateGroupInput!) {
      createGroup(input: $input) {
        result { slug }
        errors { fields message }
      }
    }
    """

    test "refuses a slug with other characters or more than 255 characters", %{conn: conn} do
      me = generate(user())

      refused = [
        {"Under_Score", "Use only lowercase letters, numbers, and hyphens"},
        {"has space", "Use only lowercase letters, numbers, and hyphens"},
        {"a/b", "Use only lowercase letters, numbers, and hyphens"},
        {String.duplicate("a", 256), "Must be at most 255 characters"}
      ]

      for {slug, message} <- refused do
        response =
          conn
          |> authenticated_conn(me)
          |> gql_post(@create_group, %{"input" => group_input(%{"slug" => slug})})
          |> json_response(200)

        assert %{"data" => %{"createGroup" => %{"result" => nil, "errors" => [error]}}} =
                 response

        assert error == %{"fields" => ["slug"], "message" => message}
      end
    end

    test "keeps a slug that follows the rule", %{conn: conn} do
      me = generate(user())

      response =
        conn
        |> authenticated_conn(me)
        |> gql_post(@create_group, %{"input" => group_input(%{"slug" => "graphql-readers-2"})})
        |> json_response(200)

      assert %{
               "data" => %{
                 "createGroup" => %{"result" => %{"slug" => "graphql-readers-2"}, "errors" => []}
               }
             } = response
    end

    defp group_input(attrs) do
      Map.merge(
        %{
          "name" => "GraphQL Readers",
          "description" => "Created through GraphQL",
          "location" => "Tucson",
          "latitude" => 32.2226,
          "longitude" => -110.9747,
          "timeZone" => "America/Phoenix",
          "isPublic" => true
        },
        attrs
      )
    end
  end
end
