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

    %{conn: login(conn, watcher), group: group}
  end

  for {words, sentence, age, days_ago} <- [
        {"Going strong", "10 huddlz in the last 12 weeks", @old, Enum.to_list(1..10)},
        {"Steady", "4 huddlz in the last 12 weeks", @old, [5, 20, 40, 60]},
        {"Steady", "4 huddlz in the last 12 weeks", @new, [1, 3, 5, 7]},
        {"Now and then", "3 huddlz in the last 12 weeks", @old, [20, 40, 60]},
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
    assert has_element?(view, "#watching-#{group.id}", "Next:")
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

    assert has_element?(view, "#watching-#{group.id}", "Happening now:")
  end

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
