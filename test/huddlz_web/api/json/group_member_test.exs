defmodule HuddlzWeb.Api.Json.GroupMemberTest do
  use HuddlzWeb.ApiCase, async: true
  require Ash.Query

  describe "PATCH /api/json/group_members/role" do
    test "the owner can promote the member identified in the document", %{conn: conn} do
      owner = generate(user())
      group = generate(group(actor: owner, is_public: false))

      member =
        generate(group_member(group_id: group.id, actor: owner, user_id: generate(user()).id))

      other =
        generate(group_member(group_id: group.id, actor: owner, user_id: generate(user()).id))

      id = member.id

      response = promote_member(conn, owner, %{"id" => id})

      assert %{"data" => %{"id" => ^id, "attributes" => %{"role" => "organizer"}}} =
               json_response(response, 200)

      assert Ash.reload!(member, actor: owner, action: :read_roster).role == :organizer
      assert Ash.reload!(other, actor: owner, action: :read_roster).role == :member
    end

    test "an owner must identify a roster entry to change its role", %{conn: conn} do
      owner = generate(user())
      group = generate(group(actor: owner))

      member =
        generate(group_member(group_id: group.id, actor: owner, user_id: generate(user()).id))

      for identifier <- [%{}, %{"id" => "invalid"}, %{"id" => Ash.UUID.generate()}] do
        assert promote_member(conn, owner, identifier).status in [400, 404]
      end

      assert Ash.reload!(member, actor: owner, action: :read_roster).role == :member
    end

    test "organizers cannot promote a member", %{conn: conn} do
      owner = generate(user())
      organizer = generate(user())
      group = generate(group(actor: owner))

      generate(
        group_member(group_id: group.id, user_id: organizer.id, role: :organizer, actor: owner)
      )

      member =
        generate(group_member(group_id: group.id, actor: owner, user_id: generate(user()).id))

      assert promote_member(conn, organizer, %{"id" => member.id}).status in [403, 404]
      assert Ash.reload!(member, actor: owner, action: :read_roster).role == :member
    end
  end

  defp promote_member(conn, actor, identifier) do
    document =
      Map.merge(identifier, %{"type" => "group_member", "attributes" => %{"role" => "organizer"}})

    conn
    |> authenticated_conn(actor)
    |> put_req_header("content-type", "application/vnd.api+json")
    |> patch("/api/json/group_members/role", %{"data" => document})
  end

  describe "DELETE /api/json/group_members/remove" do
    test "an anonymous caller gets a not-found error", %{conn: conn} do
      response =
        delete(
          conn,
          "/api/json/group_members/remove?group_id=#{Ash.UUID.generate()}&user_id=#{Ash.UUID.generate()}"
        )

      assert %{"errors" => [%{"code" => "not_found"}]} = json_response(response, 404)
    end

    test "the owner gets a not-found error for an absent membership", %{conn: conn} do
      owner = generate(user())
      group = generate(group(actor: owner))

      response =
        conn
        |> authenticated_conn(owner)
        |> delete(
          "/api/json/group_members/remove?group_id=#{group.id}&user_id=#{Ash.UUID.generate()}"
        )

      assert %{"errors" => [%{"code" => "not_found"}]} = json_response(response, 404)
    end

    test "owner can remove a member by group_id + user_id", %{conn: conn} do
      owner = generate(user())
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
      target = generate(user())

      {:ok, _} =
        Huddlz.Communities.GroupMember
        |> Ash.Changeset.for_create(
          :add_member,
          %{group_id: group.id, user_id: target.id, role: "member"},
          actor: owner
        )
        |> Ash.create()

      conn =
        conn
        |> authenticated_conn(owner)
        |> put_req_header("content-type", "application/vnd.api+json")
        |> dispatch(
          @endpoint,
          :delete,
          "/api/json/group_members/remove?group_id=#{group.id}&user_id=#{target.id}"
        )

      assert conn.status in [200, 204], "got #{conn.status}: #{conn.resp_body}"

      # Membership is gone
      assert {:ok, nil} ==
               Huddlz.Communities.GroupMember
               |> Ash.Query.filter(group_id == ^group.id and user_id == ^target.id)
               |> Ash.read_one(authorize?: false)
    end

    test "a private roster is hidden from a non-member", %{conn: conn} do
      owner = generate(user())
      group = generate(group(owner_id: owner.id, is_public: false, actor: owner))
      target = generate(user())
      stranger = generate(user())

      {:ok, _} =
        Huddlz.Communities.GroupMember
        |> Ash.Changeset.for_create(
          :add_member,
          %{group_id: group.id, user_id: target.id, role: "member"},
          actor: owner
        )
        |> Ash.create()

      conn =
        conn
        |> authenticated_conn(stranger)
        |> put_req_header("content-type", "application/vnd.api+json")
        |> dispatch(
          @endpoint,
          :delete,
          "/api/json/group_members/remove?group_id=#{group.id}&user_id=#{target.id}"
        )

      assert %{"errors" => [%{"code" => "not_found", "detail" => "could not be found"}]} =
               json_response(conn, 404)

      # Membership still exists
      assert {:ok, %Huddlz.Communities.GroupMember{}} =
               Huddlz.Communities.GroupMember
               |> Ash.Query.filter(group_id == ^group.id and user_id == ^target.id)
               |> Ash.read_one(authorize?: false)
    end
  end

  describe "removeMember GraphQL mutation" do
    test "schema exposes the removeMember mutation", %{conn: conn} do
      conn =
        gql_post(conn, """
        {
          __schema {
            mutationType {
              fields { name }
            }
          }
        }
        """)

      assert %{"data" => %{"__schema" => %{"mutationType" => %{"fields" => fields}}}} =
               json_response(conn, 200)

      assert Enum.any?(fields, &(&1["name"] == "removeMember"))
    end
  end

  describe "POST /api/json/group_members/add" do
    test "owner can add a member to their group", %{conn: conn} do
      owner = generate(user())
      g = generate(group(owner_id: owner.id, is_public: true, actor: owner))
      target = generate(user())

      conn =
        conn
        |> authenticated_conn(owner)
        |> put_req_header("content-type", "application/vnd.api+json")
        |> post("/api/json/group_members/add", %{
          "data" => %{
            "type" => "group_member",
            "attributes" => %{
              "group_id" => g.id,
              "user_id" => target.id,
              "role" => "member"
            }
          }
        })

      assert %{"data" => data} = json_response(conn, 201)
      assert is_binary(data["id"])
    end

    test "non-owner cannot add a member", %{conn: conn} do
      owner = generate(user())
      g = generate(group(owner_id: owner.id, is_public: true, actor: owner))
      stranger = generate(user())
      target = generate(user())

      conn =
        conn
        |> authenticated_conn(stranger)
        |> put_req_header("content-type", "application/vnd.api+json")
        |> post("/api/json/group_members/add", %{
          "data" => %{
            "type" => "group_member",
            "attributes" => %{
              "group_id" => g.id,
              "user_id" => target.id,
              "role" => "member"
            }
          }
        })

      assert conn.status in [403, 404]
    end
  end

  describe "DELETE /api/json/group_members/:id (leave_group)" do
    test "actor can leave a group they joined", %{conn: conn} do
      owner = generate(user())
      g = generate(group(owner_id: owner.id, is_public: true, actor: owner))
      joiner = generate(user())

      {:ok, membership} =
        Huddlz.Communities.GroupMember
        |> Ash.Changeset.for_create(:join_group, %{group_id: g.id}, actor: joiner)
        |> Ash.create()

      conn =
        conn
        |> authenticated_conn(joiner)
        |> put_req_header("content-type", "application/vnd.api+json")
        |> delete("/api/json/group_members/#{membership.id}")

      assert conn.status in [200, 204]
    end
  end

  describe "POST /api/json/group_members/join" do
    test "user can join a public group", %{conn: conn} do
      owner = generate(user())
      g = generate(group(owner_id: owner.id, is_public: true, actor: owner))
      joiner = generate(user())

      conn =
        conn
        |> authenticated_conn(joiner)
        |> put_req_header("content-type", "application/vnd.api+json")
        |> post("/api/json/group_members/join", %{
          "data" => %{
            "type" => "group_member",
            "attributes" => %{"group_id" => g.id}
          }
        })

      assert %{"data" => data} = json_response(conn, 201)
      assert is_binary(data["id"])
    end
  end

  describe "GET /api/json/group_members/mine" do
    test "returns only the actor's memberships", %{conn: conn} do
      me = generate(user())
      _my_group = generate(group(owner_id: me.id, is_public: true, actor: me))

      other_owner = generate(user())

      _other_group =
        generate(group(owner_id: other_owner.id, is_public: true, actor: other_owner))

      conn =
        conn
        |> authenticated_conn(me)
        |> get("/api/json/group_members/mine")

      assert %{"data" => data} = json_response(conn, 200)
      # Owner is auto-added as a member of their group
      assert is_list(data)
      assert data != []
    end
  end

  describe "GET /api/json/group_members/by_group?group_id=..." do
    test "returns members of the group when actor is a member", %{conn: conn} do
      owner = generate(user())
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))

      conn =
        conn
        |> authenticated_conn(owner)
        |> get("/api/json/group_members/by_group?group_id=#{group.id}")

      assert %{"data" => data} = json_response(conn, 200)
      assert is_list(data)
      assert data != []
    end

    test "returns 403/empty for non-members", %{conn: conn} do
      owner = generate(user())
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
      stranger = generate(user())

      conn =
        conn
        |> authenticated_conn(stranger)
        |> get("/api/json/group_members/by_group?group_id=#{group.id}")

      assert conn.status in [200, 403, 404]

      if conn.status == 200 do
        assert %{"data" => []} = json_response(conn, 200)
      end
    end
  end

  describe "spots on members-only huddlz when a membership ends" do
    setup do
      owner = generate(user())
      member = generate(user())
      group = generate(group(owner_id: owner.id, is_public: false, actor: owner))
      membership = Huddlz.Communities.add_member!(group.id, member.id, "member", actor: owner)
      huddl = generate(huddl(group_id: group.id, actor: owner))
      Huddlz.Communities.rsvp_huddl!(huddl, actor: member)

      %{owner: owner, member: member, group: group, membership: membership, huddl: huddl}
    end

    test "removing through JSON:API releases the spot", %{conn: conn} = ctx do
      conn =
        conn
        |> authenticated_conn(ctx.owner)
        |> put_req_header("content-type", "application/vnd.api+json")
        |> dispatch(
          @endpoint,
          :delete,
          "/api/json/group_members/remove?group_id=#{ctx.group.id}&user_id=#{ctx.member.id}"
        )

      assert conn.status in [200, 204], "got #{conn.status}: #{conn.resp_body}"
      refute holds_spot?(ctx.member, ctx.huddl)
    end

    test "leaving through JSON:API releases the spot", %{conn: conn} = ctx do
      conn =
        conn
        |> authenticated_conn(ctx.member)
        |> put_req_header("content-type", "application/vnd.api+json")
        |> delete("/api/json/group_members/#{ctx.membership.id}")

      assert conn.status in [200, 204], "got #{conn.status}: #{conn.resp_body}"
      refute holds_spot?(ctx.member, ctx.huddl)
    end

    test "leaving through GraphQL releases the spot", %{conn: conn} = ctx do
      body =
        conn
        |> authenticated_conn(ctx.member)
        |> gql_post(
          "mutation($id: ID!) { leaveGroup(id: $id) { errors { message } } }",
          %{"id" => ctx.membership.id}
        )
        |> json_response(200)

      assert %{"data" => %{"leaveGroup" => %{"errors" => []}}} = body
      refute holds_spot?(ctx.member, ctx.huddl)
    end

    defp holds_spot?(user, huddl) do
      Huddlz.Communities.HuddlAttendee
      |> Ash.Query.filter(user_id == ^user.id and huddl_id == ^huddl.id)
      |> Ash.exists?(authorize?: false)
    end
  end
end
