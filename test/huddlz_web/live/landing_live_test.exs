defmodule HuddlzWeb.LandingLiveTest do
  @moduledoc """
  What the landing page tells its crowd to act out. What visitors read and do
  there is in `test/features/landing_surface.feature`.
  """
  use HuddlzWeb.ConnCase, async: true

  import Huddlz.Generator
  import Huddlz.Test.MoxHelpers
  import Phoenix.LiveViewTest

  @new_york {40.7128, -74.006}
  @newark {40.7357, -74.1724}
  @austin {30.2672, -97.7431}

  setup do
    host = generate(user())
    {latitude, longitude} = @new_york

    group =
      generate(
        group(
          name: "City Chess",
          location: "New York, NY, USA",
          latitude: latitude,
          longitude: longitude,
          actor: host
        )
      )

    %{host: host, group: group}
  end

  test "the crowd acts out the next huddlz to meet in person", %{conn: conn} = context do
    later = meet(context, title: "Chess in the park", starts_in: 3)
    sooner = meet(context, title: "Harbor walk", starts_in: 2)
    meet(context, title: "Chess call", starts_in: 1, event_type: :virtual)

    assert [first, second] = cast(conn)

    assert first == %{
             title: "Harbor walk",
             group: "City Chess",
             going: 0,
             when: Calendar.strftime(Date.add(eastern_today(), 2), "%a 2:00 PM"),
             near: "New York",
             path: ~p"/groups/#{context.group.slug}/huddlz/#{sooner.id}"
           }

    assert second.path == ~p"/groups/#{context.group.slug}/huddlz/#{later.id}"
  end

  test "a huddl that repeats is acted out once", %{conn: conn} = context do
    next = meet(context, title: "Chess club", starts_in: 1)
    meet(context, title: "Chess club", starts_in: 8)

    assert [%{path: path}] = cast(conn)
    assert path =~ next.id
  end

  test "a huddl in the next town over is near its group's city", %{conn: conn} = context do
    meet(context, title: "Newark picnic", at: @newark)

    assert [%{title: "Newark picnic", near: "New York"}] = cast(conn)
  end

  test "a huddl far from its group's city isn't near it", %{conn: conn} = context do
    meet(context, title: "Austin picnic", at: @austin)

    assert [%{title: "Austin picnic", near: nil}] = cast(conn)
  end

  test "a huddl without a position isn't near anywhere", %{conn: conn} = context do
    meet(context, title: "Harbor walk", at: {nil, nil})

    assert [%{title: "Harbor walk", near: nil}] = cast(conn)
  end

  test "private huddlz stay out of the plaza", %{conn: conn, host: host} do
    private = generate(group(is_public: false, actor: host))
    meet(%{host: host, group: private}, title: "Secret chess", is_private: true)

    assert cast(conn) == []
  end

  test "picking a place brings in the people near it", %{conn: conn} = context do
    meet(context, title: "Harbor walk", at: @new_york)
    meet(context, title: "Austin picnic", at: @austin)
    stub_places_autocomplete(%{"aus" => [:austin]})
    stub_place_details(:defaults)

    {:ok, view, _html} = live(conn, ~p"/")

    view
    |> element("#location-autocomplete-input")
    |> render_change(%{"location-autocomplete_search" => "aus"})

    render_async(view)
    view |> element("[role='option']", "Austin") |> render_click()
    render_async(view)

    assert_push_event(view, "plaza:place", %{name: "Austin"})
    assert ["Austin picnic"] = view |> cast() |> Enum.map(& &1.title)
  end

  # The database takes no text with a null byte in it, so this search fails.
  test "a search that fails doesn't say that nobody has started it", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    view |> form("#landing-search", search: %{q: "chess\0"}) |> render_change()

    assert has_element?(view, "h1", "What are you into?")
    refute has_element?(view, "a", "Start the first one")
  end

  defp cast(%Plug.Conn{} = conn) do
    {:ok, view, _html} = live(conn, ~p"/")
    cast(view)
  end

  defp cast(view) do
    render_hook(view, "cast")
    assert_reply(view, %{huddlz: huddlz})
    huddlz
  end

  defp meet(%{host: host, group: group}, opts) do
    {starts_in, opts} = Keyword.pop(opts, :starts_in, 1)
    {{latitude, longitude}, opts} = Keyword.pop(opts, :at, @new_york)
    starts_at = two_pm(starts_in)

    generate(
      huddl_at_location(
        Keyword.merge(
          [
            group_id: group.id,
            creator_id: host.id,
            starts_at: starts_at,
            ends_at: DateTime.add(starts_at, 2, :hour),
            latitude: latitude,
            longitude: longitude,
            time_zone: "America/New_York"
          ],
          opts
        )
      )
    )
  end

  defp two_pm(days_from_now) do
    eastern_today()
    |> Date.add(days_from_now)
    |> DateTime.new!(~T[14:00:00], "America/New_York")
    |> DateTime.shift_zone!("Etc/UTC")
  end
end
