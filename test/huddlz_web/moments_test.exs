defmodule HuddlzWeb.MomentsTest do
  use ExUnit.Case, async: true

  import HuddlzWeb.Moments

  test "the day is over at the next midnight" do
    today = today("Etc/UTC")
    midnight = DateTime.new!(Date.add(today, 1), ~T[00:00:00])

    assert_in_delta DateTime.diff(end_of_day("Etc/UTC"), midnight), 0, 1
  end

  test "an open page wakes at the next moment, and not at one it no longer names" do
    now = DateTime.utc_now()
    past = DateTime.add(now, -1, :hour)

    page()
    |> wake_at([DateTime.add(now, 100, :millisecond)])
    |> wake_at([past, DateTime.add(now, 700, :millisecond), DateTime.add(now, 90, :day)])

    refute_receive :moment_passed, 900
    assert_receive :moment_passed, 2_000
    refute_receive :moment_passed, 100
  end

  test "a countdown in hours changes at every whole hour before the moment" do
    now = DateTime.utc_now()
    in_minutes = fn moment -> round(DateTime.diff(next_whole_hour(moment), now) / 60) end

    assert in_minutes.(DateTime.add(now, 3 * 60 + 20, :minute)) == 20
    assert in_minutes.(DateTime.add(now, 20, :minute)) == 20
  end

  test "a page with nothing ahead of it does not wake" do
    socket = wake_at(page(), [DateTime.add(DateTime.utc_now(), -1, :hour)])
    assert socket.assigns.moment_timer == nil
  end

  defp page, do: %Phoenix.LiveView.Socket{transport_pid: self()}
end
