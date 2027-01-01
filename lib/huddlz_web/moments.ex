defmodule HuddlzWeb.Moments do
  @moduledoc """
  Wakes an open page when time alone changes what it shows.

  Nothing is written when a huddl starts or ends, an invitation expires or a
  day turns, so nothing is announced either. A page names the moments it
  shows something about, and hears `:moment_passed` at the next one.
  """

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [connected?: 1]

  # An Erlang timer holds about seven weeks. No page stays open for one.
  @longest_wait :timer.hours(24 * 30)
  # The page reads again by the database's clock, which can be a little behind.
  @margin 500

  @doc "Wakes the page at the next of these moments, and at none it named before."
  def wake_at(socket, moments) do
    if timer = socket.assigns[:moment_timer], do: Process.cancel_timer(timer)
    now = DateTime.utc_now()

    next =
      moments
      |> Enum.map(&DateTime.diff(&1, now, :millisecond))
      |> Enum.filter(&(&1 > 0))
      |> Enum.min(fn -> nil end)

    timer =
      if next && connected?(socket),
        do: Process.send_after(self(), :moment_passed, min(next, @longest_wait) + @margin)

    assign(socket, :moment_timer, timer)
  end

  @doc "When each huddl starts and ends."
  def starts_and_ends(huddlz), do: Enum.flat_map(huddlz, &[&1.starts_at, &1.ends_at])

  @doc "When a countdown in hours to this moment next changes, the moment itself included."
  def next_whole_hour(moment) do
    now = DateTime.utc_now()
    left = moment |> DateTime.diff(now, :millisecond) |> Integer.mod(:timer.hours(1))
    DateTime.add(now, left, :millisecond)
  end

  @doc "The date it is now in a time zone."
  def today(time_zone), do: time_zone |> DateTime.now!() |> DateTime.to_date()

  @doc """
  When the day is over in a time zone, give or take an hour on the two days a
  year the clocks change.
  """
  def end_of_day(time_zone) do
    now = DateTime.now!(time_zone)
    {seconds, _microseconds} = now |> DateTime.to_time() |> Time.to_seconds_after_midnight()
    DateTime.add(now, 24 * 60 * 60 - seconds)
  end
end
