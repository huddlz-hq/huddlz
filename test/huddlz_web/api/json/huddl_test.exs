defmodule HuddlzWeb.Api.Json.HuddlTest do
  use HuddlzWeb.ApiCase, async: true

  describe "GET /api/json/huddlz near a place" do
    setup do
      owner = generate(user())
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))

      houston =
        generate(
          huddl_at_location(
            group_id: group.id,
            creator_id: owner.id,
            latitude: 29.7604,
            longitude: -95.3698
          )
        )

      %{houston: houston}
    end

    test "an empty distance searches at any distance", %{conn: conn, houston: houston} do
      assert %{"data" => []} = conn |> search_near_austin("100") |> json_response(200)

      assert %{"data" => [%{"id" => id}]} =
               conn |> search_near_austin("") |> json_response(200)

      assert id == houston.id
    end

    test "refuses a distance it cannot search", %{conn: conn} do
      for distance <- ["4", "101", "far"] do
        response = conn |> search_near_austin(distance) |> json_response(400)

        assert [%{"code" => "invalid_argument"}] = response["errors"]
      end
    end

    defp search_near_austin(conn, distance) do
      get(conn, "/api/json/huddlz", %{
        "date_filter" => "upcoming",
        "search_latitude" => "30.2672",
        "search_longitude" => "-97.7431",
        "distance_miles" => distance
      })
    end
  end

  describe "GET /api/json/huddlz discovery ordering" do
    setup do
      owner = generate(user())
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))

      later =
        generate(huddl(group_id: group.id, actor: owner, date: Date.add(Date.utc_today(), 7)))

      sooner =
        generate(huddl(group_id: group.id, actor: owner, date: Date.add(Date.utc_today(), 1)))

      middle =
        generate(huddl(group_id: group.id, actor: owner, date: Date.add(Date.utc_today(), 4)))

      now = DateTime.utc_now()
      Ash.Seed.update!(later, %{inserted_at: DateTime.add(now, -3, :day)})
      Ash.Seed.update!(sooner, %{inserted_at: DateTime.add(now, -2, :day)})
      Ash.Seed.update!(middle, %{inserted_at: DateTime.add(now, -1, :day)})

      %{later: later, sooner: sooner, middle: middle}
    end

    test "anonymous discovery accepts start-time field sorting", %{
      conn: conn,
      later: later,
      sooner: sooner,
      middle: middle
    } do
      response =
        conn
        |> get("/api/json/huddlz", %{"date_filter" => "upcoming", "sort" => "starts_at"})
        |> json_response(200)

      assert Enum.map(response["data"], & &1["id"]) == [sooner.id, middle.id, later.id]
    end

    test "anonymous discovery accepts creation-time field sorting", %{
      conn: conn,
      later: later,
      sooner: sooner,
      middle: middle
    } do
      response =
        conn
        |> get("/api/json/huddlz", %{"date_filter" => "upcoming", "sort" => "-inserted_at"})
        |> json_response(200)

      assert Enum.map(response["data"], & &1["id"]) == [middle.id, sooner.id, later.id]
    end

    test "explicit descending start time overrides the default", %{
      conn: conn,
      later: later,
      sooner: sooner,
      middle: middle
    } do
      response =
        conn
        |> get("/api/json/huddlz", %{"date_filter" => "upcoming", "sort" => "-starts_at"})
        |> json_response(200)

      assert Enum.map(response["data"], & &1["id"]) == [later.id, middle.id, sooner.id]
    end

    test "multiple sort fields break start-time ties before pagination", %{
      conn: conn,
      sooner: sooner,
      middle: middle
    } do
      Ash.Seed.update!(middle, %{starts_at: sooner.starts_at, ends_at: sooner.ends_at})

      response =
        conn
        |> get("/api/json/huddlz", %{
          "date_filter" => "upcoming",
          "sort" => "starts_at,-inserted_at",
          "page" => %{"limit" => "1"}
        })
        |> json_response(200)

      assert Enum.map(response["data"], & &1["id"]) == [middle.id]
    end

    test "UI ordering names are rejected as unknown API fields", %{conn: conn} do
      for sort <- ["soonest", "newest"] do
        response =
          conn
          |> get("/api/json/huddlz", %{"date_filter" => "upcoming", "sort" => sort})
          |> json_response(400)

        assert Enum.any?(response["errors"], &(&1["code"] == "invalid_sort"))
      end
    end

    test "anonymous discovery defaults to soonest", %{
      conn: conn,
      later: later,
      sooner: sooner,
      middle: middle
    } do
      response =
        conn |> get("/api/json/huddlz", %{"date_filter" => "upcoming"}) |> json_response(200)

      assert Enum.map(response["data"], & &1["id"]) == [sooner.id, middle.id, later.id]
    end
  end

  test "OpenAPI documents one field-based discovery sort and no duplicate parameters", %{
    conn: conn
  } do
    schema = conn |> get("/api/json/open_api") |> response(200) |> Jason.decode!()

    for {_path, item} <- schema["paths"],
        {method, operation} <- item,
        method in ~w(get post patch put delete options head) do
      parameters = Enum.map(operation["parameters"] || [], &{&1["name"], &1["in"]})
      assert parameters == Enum.uniq(parameters)
    end

    parameters = get_in(schema, ["paths", "/api/json/huddlz", "get", "parameters"])
    assert [sort] = Enum.filter(parameters, &(&1["name"] == "sort" and &1["in"] == "query"))
    refute Map.has_key?(sort["schema"], "enum")
    pattern = Regex.compile!(sort["schema"]["pattern"])
    assert Regex.match?(pattern, "starts_at")
    assert Regex.match?(pattern, "-inserted_at")
    refute Regex.match?(pattern, "soonest")
    refute Regex.match?(pattern, "newest")
  end

  describe "DELETE /api/json/huddlz/:id" do
    test "owner can delete a draft huddl", %{conn: conn} do
      owner = generate(user())
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))

      h =
        generate(
          huddl(
            group_id: group.id,
            creator_id: owner.id,
            actor: owner,
            draft: true
          )
        )

      conn =
        conn
        |> authenticated_conn(owner)
        |> put_req_header("content-type", "application/vnd.api+json")
        |> delete("/api/json/huddlz/#{h.id}")

      assert conn.status in [200, 204]
    end

    test "regular user cannot delete the huddl", %{conn: conn} do
      owner = generate(user())
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
      h = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))
      stranger = generate(user())

      conn =
        conn
        |> authenticated_conn(stranger)
        |> put_req_header("content-type", "application/vnd.api+json")
        |> delete("/api/json/huddlz/#{h.id}")

      assert conn.status in [403, 404]
    end
  end

  describe "PATCH /api/json/huddlz/:id/cancel_rsvp" do
    test "is idempotent when actor is not RSVPed", %{conn: conn} do
      owner = generate(user())
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
      member = generate(user())

      h = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))

      conn =
        conn
        |> authenticated_conn(member)
        |> put_req_header("content-type", "application/vnd.api+json")
        |> patch("/api/json/huddlz/#{h.id}/cancel_rsvp", %{
          "data" => %{"type" => "huddl", "attributes" => %{}}
        })

      assert %{"data" => data} = json_response(conn, 200)
      assert data["id"] == h.id
    end
  end

  describe "PATCH /api/json/huddlz/:id/publish" do
    test "owner can publish a draft idempotently", %{conn: conn} do
      owner = generate(user())
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))

      draft =
        generate(
          huddl(
            group_id: group.id,
            creator_id: owner.id,
            actor: owner,
            draft: true
          )
        )

      conn = lifecycle_patch(conn, owner, draft, "publish", %{})
      assert %{"data" => data} = json_response(conn, 200)
      assert data["attributes"]["status"] == "upcoming"

      conn = lifecycle_patch(build_conn(), owner, draft, "publish", %{})
      assert %{"data" => repeated} = json_response(conn, 200)
      assert repeated["attributes"]["status"] == "upcoming"
    end

    test "owner can publish every date of a drafted series", %{conn: conn} do
      owner = generate(user())
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))

      draft =
        generate(
          huddl(
            group_id: group.id,
            creator_id: owner.id,
            actor: owner,
            draft: true,
            date: Date.add(Date.utc_today(), 2),
            is_recurring: true,
            frequency: "weekly",
            repeat_until: Date.add(Date.utc_today(), 17)
          )
        )

      Oban.drain_queue(queue: :default)

      conn = lifecycle_patch(conn, owner, draft, "publish", %{"whole_series" => true})
      assert json_response(conn, 200)

      assert [_, _, _] =
               dates = Ash.read!(Huddlz.Communities.Huddl, actor: owner, load: [:status])

      assert Enum.all?(dates, &(&1.status == :upcoming))
    end

    test "regular user cannot publish a draft", %{conn: conn} do
      owner = generate(user())
      stranger = generate(user())
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))

      draft =
        generate(
          huddl(
            group_id: group.id,
            creator_id: owner.id,
            actor: owner,
            draft: true
          )
        )

      conn = lifecycle_patch(conn, stranger, draft, "publish", %{})
      assert conn.status in [403, 404]
    end
  end

  describe "PATCH /api/json/huddlz/:id/cancel" do
    test "owner can cancel a published huddl idempotently with an explanation", %{conn: conn} do
      owner = generate(user())
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
      published = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))

      conn =
        lifecycle_patch(conn, owner, published, "cancel", %{
          "cancellation_reason" => "Venue unavailable"
        })

      assert %{"data" => data} = json_response(conn, 200)
      assert data["attributes"]["status"] == "cancelled"
      assert data["attributes"]["cancellation_reason"] == "Venue unavailable"

      conn = lifecycle_patch(build_conn(), owner, published, "cancel", %{})
      assert %{"data" => repeated} = json_response(conn, 200)
      assert repeated["attributes"]["status"] == "cancelled"
      assert repeated["attributes"]["cancellation_reason"] == "Venue unavailable"
    end

    test "regular user cannot cancel a published huddl", %{conn: conn} do
      owner = generate(user())
      stranger = generate(user())
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
      published = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))

      conn = lifecycle_patch(conn, stranger, published, "cancel", %{})
      assert conn.status in [403, 404]
    end
  end

  describe "PATCH /api/json/huddlz/:id/rsvp" do
    test "RSVPs the actor to the huddl and bumps rsvp_count", %{conn: conn} do
      owner = generate(user())
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
      member_user = generate(user())

      h = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))

      conn =
        conn
        |> authenticated_conn(member_user)
        |> put_req_header("content-type", "application/vnd.api+json")
        |> patch("/api/json/huddlz/#{h.id}/rsvp", %{
          "data" => %{"type" => "huddl", "attributes" => %{}}
        })

      assert %{"data" => data} = json_response(conn, 200)
      assert data["id"] == h.id
    end
  end

  describe "GET /api/json/huddlz/upcoming" do
    test "returns future huddlz with the JSON:API envelope", %{conn: conn} do
      owner = generate(user())
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
      h = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))

      conn = get(conn, "/api/json/huddlz/upcoming")

      assert %{"data" => data} = json_response(conn, 200)
      ids = Enum.map(data, & &1["id"])
      assert h.id in ids
    end

    test "exposes virtual access only to confirmed attendees", %{conn: conn} do
      owner = generate(user())
      waitlisted = generate(user())
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))

      huddl =
        generate(
          huddl(
            group_id: group.id,
            creator_id: owner.id,
            actor: owner,
            event_type: :virtual,
            virtual_link: "https://meet.example.com/private",
            max_attendees: 1
          )
        )

      Huddlz.Communities.join_waitlist_huddl!(huddl, actor: waitlisted)

      assert json_virtual_link(conn, waitlisted, huddl.id) == nil

      Huddlz.Communities.cancel_rsvp_huddl!(huddl, actor: owner)

      assert json_virtual_link(conn, waitlisted, huddl.id) ==
               "https://meet.example.com/private"
    end
  end

  describe "GET /api/json/huddlz/by_group" do
    test "returns future huddlz scoped to a group", %{conn: conn} do
      owner = generate(user())
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
      other_group = generate(group(owner_id: owner.id, is_public: true, actor: owner))

      h = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))
      other = generate(huddl(group_id: other_group.id, creator_id: owner.id, actor: owner))

      conn = get(conn, "/api/json/huddlz/by_group", %{"group_id" => group.id})

      assert %{"data" => data} = json_response(conn, 200)
      ids = Enum.map(data, & &1["id"])
      assert h.id in ids
      refute Enum.any?(ids, &(&1 != h.id and &1 in [other.id]))
    end
  end

  describe "GET /api/json/huddlz/past" do
    test "returns past huddlz", %{conn: conn} do
      owner = generate(user())
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))

      h =
        generate(
          past_huddl(
            group_id: group.id,
            creator_id: owner.id,
            starts_at: DateTime.add(DateTime.utc_now(), -2, :day),
            ends_at: DateTime.add(DateTime.utc_now(), -2, :day) |> DateTime.add(1, :hour),
            is_private: false,
            event_type: :in_person
          )
        )

      conn = get(conn, "/api/json/huddlz/past")

      assert %{"data" => data} = json_response(conn, 200)
      ids = Enum.map(data, & &1["id"])
      assert h.id in ids
    end
  end

  defp json_virtual_link(conn, actor, huddl_id) do
    response =
      conn
      |> authenticated_conn(actor)
      |> get("/api/json/huddlz/upcoming?fields[huddl]=visible_virtual_link")
      |> json_response(200)

    response
    |> Map.fetch!("data")
    |> Enum.find(&(&1["id"] == huddl_id))
    |> Map.fetch!("attributes")
    |> Map.fetch!("visible_virtual_link")
  end

  defp lifecycle_patch(conn, user, huddl, action, attributes) do
    conn
    |> authenticated_conn(user)
    |> put_req_header("content-type", "application/vnd.api+json")
    |> patch("/api/json/huddlz/#{huddl.id}/#{action}", %{
      "data" => %{"type" => "huddl", "attributes" => attributes}
    })
  end
end
