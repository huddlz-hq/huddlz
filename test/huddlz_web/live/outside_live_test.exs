defmodule HuddlzWeb.OutsideLiveTest do
  @moduledoc "What the model is told, which no page shows as text."
  use HuddlzWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Huddlz.Outside

  setup do
    owner = generate(user())
    %{owner: owner, group: generate(group(is_public: true, actor: owner))}
  end

  defp meet(%{owner: owner, group: group}, opts) do
    [group_id: group.id, creator_id: owner.id, latitude: 29.91994, longitude: -81.32391]
    |> Keyword.merge(opts)
    |> past_huddl()
    |> generate()
  end

  defp model(conn) do
    {:ok, view, _html} = live(conn, ~p"/outside")
    render_hook(view, "open")
    assert_reply(view, reply)
    reply
  end

  test "a huddl is as long as the clock on the wall says", %{conn: conn} = context do
    # The clocks went forward at 2 am that night.
    meet(context, starts_at: ~U[2026-03-08 06:32:00Z], ends_at: ~U[2026-03-08 08:32:00Z])

    %{huddlz: [huddl]} = model(conn)

    assert %{day: ~D[2026-03-08], hours: 3.0} = huddl
    assert_in_delta huddl.hour, 1 + 32 / 60, 0.001
  end

  test "the model is told where the maps are, and a browser may keep them", %{conn: conn} do
    %{map: area, places: places} = model(conn)
    assert %{map: map} = Enum.find(places, &(&1.name == "St. Augustine"))

    for path <- [area, map] do
      conn = get(conn, path)
      assert ["public, max-age=31536000, immutable"] = get_resp_header(conn, "cache-control")
      assert %{"water" => [_ | _]} = json_response(conn, 200)
    end

    conn = conn |> put_req_header("accept-encoding", "br, gzip") |> get(map)
    assert ["gzip"] = get_resp_header(conn, "content-encoding")
    assert %{"streets" => [_ | _]} = conn.resp_body |> :zlib.gunzip() |> Jason.decode!()
  end

  test "a hidden neighborhood is nowhere on the page, for staff too", %{conn: conn} = context do
    meet(context, title: "Morning Cowork")
    hide("St. Augustine")
    admin = generate(user(role: :admin))

    for conn <- [conn, login(conn, admin)] do
      {:ok, view, html} = live(conn, ~p"/outside")
      refute html =~ "Morning Cowork"
      render_hook(view, "open")
      assert_reply(view, %{places: places})
      refute "St. Augustine" in Enum.map(places, & &1.name)
    end
  end

  test "waves reach the model while it is open, without a word on whose they are", context do
    %{conn: conn, owner: owner} = context
    huddl = meet(context, title: "Morning Cowork")
    {:ok, view, _html} = live(conn, ~p"/outside")

    Outside.dress!(%{top: :pink}, actor: owner)
    Outside.leave_wave!(huddl.id, :party, actor: owner)

    assert_push_event(view, "outside:waves", %{waves: waves})
    assert %{count: 1, people: [person]} = waves[huddl.id]
    assert %{coat: "#ff7ab8", hello: "🎉"} = person

    assert Map.keys(person) -- [:hello, :skin, :style, :hair, :coat, :legs, :flare] ==
             []
  end

  describe "with another area" do
    setup do
      area =
        Ash.Seed.seed!(Outside.Area, %{
          name: "Austin",
          latitude: 30.266,
          longitude: -97.744,
          time_zone: "America/Chicago",
          map: "{}"
        })

      Ash.Seed.seed!(Outside.Neighborhood, %{
        area_id: area.id,
        name: "Downtown",
        latitude: 30.266,
        longitude: -97.744,
        reach: 1800,
        map: "{}"
      })

      %{austin: area}
    end

    defp living_at(latitude, longitude),
      do: generate(user(home_latitude: latitude, home_longitude: longitude))

    test "someone's own part of the country comes first", %{conn: conn} do
      assert %{area: %{name: "Northeast Florida"}, away: false} = model(conn)

      assert %{area: %{name: "Austin"}, away: false} =
               model(login(conn, living_at(30.4, -97.7)))
    end

    test "someone who lives far from all of it gets the closest, from far above", %{conn: conn} do
      denver = living_at(39.74, -104.99)
      assert %{area: %{name: "Austin"}, away: true} = model(login(conn, denver))
    end

    test "a visitor starts where the most is still to come", %{conn: conn} = context do
      from_now = &DateTime.add(DateTime.utc_now(), &1, :hour)
      for _ <- 1..2, do: meet(context, starts_at: from_now.(-3), ends_at: from_now.(-1))

      meet(context,
        latitude: 30.266,
        longitude: -97.744,
        starts_at: from_now.(-1),
        ends_at: from_now.(1)
      )

      assert %{area: %{name: "Austin"}} = model(conn)
    end

    test "every area is on the map, with the days people met there", %{conn: conn} = context do
      meet(context, starts_at: ~U[2026-03-08 06:32:00Z], ends_at: ~U[2026-03-08 08:32:00Z])

      # It was still the day before in Austin.
      meet(context,
        latitude: 30.266,
        longitude: -97.744,
        time_zone: "America/Chicago",
        starts_at: ~U[2026-03-08 04:00:00Z],
        ends_at: ~U[2026-03-08 06:00:00Z]
      )

      days = Map.new(model(conn).areas, &{&1.name, &1.days})
      assert %{"Northeast Florida" => [~D[2026-03-08]], "Austin" => [~D[2026-03-07]]} = days
    end

    test "going there changes the address and tells the model what is on", context do
      %{conn: conn, austin: %{id: id}} = context
      {:ok, view, _html} = live(conn, ~p"/outside")
      world = world_id(view)

      view |> element("#outside-list a", "Austin") |> render_click()

      assert_patch(view, ~p"/outside?area=#{id}")
      assert_push_event(view, "outside:area", %{area: %{id: ^id}, places: [_], waves: %{}})
      assert has_element?(view, "#outside-list h1", "Austin")
      assert world_id(view) == world
    end

    test "a page that reconnects lets go of an area that is hidden by now", context do
      %{conn: conn, austin: %{id: id}} = context
      hide("Downtown")
      florida = world_id(conn, ~p"/outside")

      assert world_id(conn, ~p"/outside?area=#{id}") != florida
    end

    test "a page that reconnects gets to know a new area", %{conn: conn} do
      hide("Downtown")
      before = world_id(conn, ~p"/outside")
      show("Downtown")

      assert world_id(conn, ~p"/outside") != before
    end
  end

  defp hide(name), do: name |> neighborhood() |> Outside.hide_neighborhood!(authorize?: false)
  defp show(name), do: name |> neighborhood() |> Outside.show_neighborhood!(authorize?: false)

  defp neighborhood(name),
    do: Enum.find(Outside.list_neighborhoods!(authorize?: false), &(&1.name == name))

  # A page that reconnects has to let go of what it may no longer show.
  test "changed huddlz make it another model", %{conn: conn} = context do
    huddl = meet(context, title: "Morning Cowork")
    before = world_id(conn, ~p"/outside")
    assert world_id(conn, ~p"/outside") == before

    Ash.Seed.update!(huddl, %{is_private: true})
    assert world_id(conn, ~p"/outside") != before
  end

  defp world_id(conn, path) do
    {:ok, view, _html} = live(conn, path)
    world_id(view)
  end

  defp world_id(view) do
    [id] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query(".outside-world")
      |> LazyHTML.attribute("id")

    id
  end
end
