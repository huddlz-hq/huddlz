defmodule HuddlzWeb.WatchLiveTest do
  @moduledoc "What the Watch page says about a group, from how often it meets."
  use HuddlzWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Huddlz.Communities

  @new 14
  @old 365

  setup %{conn: conn} do
    owner = generate(user())
    watcher = generate(user())
    group = generate(group(owner_id: owner.id, actor: owner))
    Communities.watch_group!(group.id, actor: watcher)

    %{conn: login(conn, watcher), group: group, watcher: watcher}
  end

  for {words, sentence, age, days_ago} <- [
        {"Going strong", "10 huddlz in the last 12 weeks", @old, Enum.to_list(1..10)},
        {"Steady", "3 huddlz in the last 12 weeks", @old, [20, 50, 80]},
        {"Steady", "3 huddlz in the last 12 weeks", @new, [1, 4, 7]},
        {"Now and then", "2 huddlz in the last 12 weeks", @old, [20, 50]},
        {"Now and then", "1 huddl in the last 12 weeks, with 0 RSVPs.", @old, [20]},
        {"Just starting out", "1 huddl in the last 12 weeks", @new, [3]},
        {"Just starting out", "No public huddlz in the last 12 weeks.", @new, []},
        {"Gone quiet", "4 huddlz in the last 12 weeks", @old, [50, 55, 60, 65]},
        {"Gone quiet", "No public huddlz in the last 12 weeks.", @old, [100]}
      ] do
    test "a group #{age} days old that met #{inspect(days_ago)} days ago: #{words}",
         %{conn: conn, group: group} do
      Ash.Seed.update!(group, %{created_at: days_from_now(-unquote(age))})
      for days <- unquote(days_ago), do: held(group, -days)

      {:ok, view, _html} = live(conn, ~p"/watch")

      assert has_element?(view, "#watching-#{group.id}", unquote(words))
      assert has_element?(view, "#watching-#{group.id}", unquote(sentence))
      assert has_element?(view, "#watching-#{group.id}", "Nothing public planned right now.")
    end
  end

  test "RSVPs are averaged over the huddlz", %{conn: conn, group: group} do
    for {days, rsvps} <- [{-5, 1}, {-12, 2}, {-19, 6}] do
      huddl = held(group, days)
      for _ <- 1..rsvps, do: attended!(huddl, generate(user()))
    end

    {:ok, view, _html} = live(conn, ~p"/watch")

    assert has_element?(view, "#watching-#{group.id}", "with about 3 RSVPs each.")
  end

  test "a group with something planned has not gone quiet", %{conn: conn, group: group} do
    Ash.Seed.update!(group, %{created_at: days_from_now(-@old)})
    held(group, 10)

    {:ok, view, _html} = live(conn, ~p"/watch")

    assert has_element?(view, "#watching-#{group.id}", "Now and then")
    refute has_element?(view, "#watching-#{group.id}", "Nothing public planned")
  end

  test "a huddl that has started says so", %{conn: conn, group: group} do
    started = DateTime.add(DateTime.utc_now(), -10, :minute)

    generate(
      past_huddl(
        group_id: group.id,
        creator_id: group.owner_id,
        starts_at: started,
        ends_at: DateTime.add(started, 1, :hour)
      )
    )

    {:ok, view, _html} = live(conn, ~p"/watch")

    assert has_element?(view, "#watching-#{group.id}", "Happening now")
  end

  test "a group with its next huddl further off still has its lights on",
       %{conn: conn, group: group} do
    huddl = held(group, 60)

    {:ok, view, _html} = live(conn, ~p"/watch")

    assert has_element?(view, "#watching-#{group.id}", huddl.title)
    assert has_element?(view, "#house-#{group.id}", huddl.title)
    refute has_element?(view, "#neighborhood button", "Any day")
  end

  test "only the first few plans are listed", %{conn: conn, group: group} do
    for days <- 1..5, do: held(group, days)

    {:ok, view, _html} = live(conn, ~p"/watch")

    assert has_element?(view, "#watching-#{group.id}", "2 more in the next 4 weeks")
  end

  test "picking a day lists a huddl that is further down", %{conn: conn, group: group} do
    [first, _second, _third, last] = for days <- [2, 4, 6, 8], do: held(group, days)
    {:ok, view, _html} = live(conn, ~p"/watch")
    day = last |> HuddlzWeb.HuddlSchedule.local_starts_at() |> DateTime.to_date()

    refute has_element?(view, "#watching-#{group.id}", last.title)
    view |> element("#neighborhood button[phx-value-day='#{day}']") |> render_click()

    assert has_element?(view, "#watching-#{group.id}", last.title)
    refute has_element?(view, "#watching-#{group.id}", first.title)
  end

  test "a huddl someone is waitlisted for says so",
       %{conn: conn, group: group, watcher: watcher} do
    huddl = held(group, 3) |> Ash.Seed.update!(%{max_attendees: 1})
    Communities.rsvp_huddl!(huddl, actor: generate(user()))
    Communities.join_waitlist_huddl!(huddl, actor: watcher)

    {:ok, view, _html} = live(conn, ~p"/watch")

    assert has_element?(view, "#neighborhood", "1 going. You're on the waitlist.")
    assert has_element?(view, "#watching-#{group.id}", "You're on the waitlist")
  end

  test "a dark house does not say you're going on the day picked",
       %{conn: conn, group: group, watcher: watcher} do
    Communities.rsvp_huddl!(held(group, 3), actor: watcher)
    other = generate(group(owner_id: group.owner_id))
    Communities.watch_group!(other.id, actor: watcher)
    day = held(other, 5) |> HuddlzWeb.HuddlSchedule.local_starts_at() |> DateTime.to_date()
    {:ok, view, _html} = live(conn, ~p"/watch")

    assert has_element?(view, "#house-#{group.id}", "You're going")
    view |> element("#neighborhood button[phx-value-day='#{day}']") |> render_click()

    refute has_element?(view, "#house-#{group.id}", "You're going")
  end

  test "viewing as someone does not count as them using it", %{group: group} do
    admin = generate(user(role: :admin))
    watcher = generate(user())
    Communities.watch_group!(group.id, actor: watcher)
    conn = Phoenix.ConnTest.build_conn() |> login(admin) |> view_as(watcher)

    {:ok, view, _html} = live(conn, ~p"/watch")

    assert has_element?(view, "#watching-#{group.id}")
    assert Ash.count!(Communities.WatchDay, authorize?: false) == 0
  end

  defp view_as(conn, person), do: post(conn, ~p"/admin/impersonations/#{person.id}")

  defp held(group, days) do
    starts_at = days_from_now(days)

    generate(
      past_huddl(
        group_id: group.id,
        creator_id: group.owner_id,
        starts_at: starts_at,
        ends_at: DateTime.add(starts_at, 1, :hour)
      )
    )
  end

  defp days_from_now(days), do: DateTime.add(DateTime.utc_now(), days, :day)
end
