defmodule Huddlz.Admin.WatchStats do
  @moduledoc """
  The Neighborhood watch figures of the admin overview: how many people open
  the page, how many are watching, and what watching a group led to.

  Counts only, never who watches what: a watch is private to the person
  (see `Huddlz.Communities.GroupWatch`). Called by `Huddlz.Admin.PlatformStats`,
  which has already narrowed the window to the groups the administrator may see.
  """

  require Ash.Query

  alias Huddlz.Communities.{GroupWatch, MembershipHistory, WatchDay}

  @doc """
  The figures for a window, given its standing RSVPs.

    * `opened`, `previous` — distinct people who opened the page in the
      period, and in the period before (nil unless measured all through it)
    * `people`, `groups` — how many people are watching a group they have not
      joined right now, and how many groups are watched
    * `next` — the watches begun in the period and still kept, first match
      wins: `joined` the group, `rsvped` to one of its huddlz, or `watching`
    * `measured_since` — the first day anyone opened the page, when the period
      reaches back before it, otherwise nil
  """
  def compute(rsvps, %{start: start, previous_start: previous_start} = window) do
    [start_day, previous_day] = Enum.map([start, previous_start], &DateTime.to_date/1)
    first_day = Ash.min!(WatchDay, :day, authorize?: false)
    days = WatchDay |> Ash.Query.filter(day >= ^previous_day) |> Ash.read!(authorize?: false)

    watches = watches(window)
    history = MembershipHistory.load(window.group_ids, Enum.map(watches, & &1.user_id), start)

    watching = Enum.reject(watches, &MembershipHistory.member_now?(history, pair(&1)))
    rsvps = Enum.group_by(rsvps, &pair/1, & &1.rsvped_at)
    begun = Enum.filter(watches, &(DateTime.compare(&1.inserted_at, start) != :lt))
    next = Enum.frequencies_by(begun, &outcome(&1, rsvps, history))

    %{
      opened: people(days, start_day, nil),
      previous: if(covered?(first_day, previous_day), do: people(days, previous_day, start_day)),
      people: distinct(watching, & &1.user_id),
      groups: distinct(watching, & &1.group_id),
      next: Map.merge(%{joined: 0, rsvped: 0, watching: 0}, next),
      measured_since: if(not covered?(first_day, start_day), do: first_day)
    }
  end

  defp watches(%{group_ids: group_ids}) do
    GroupWatch
    |> Ash.Query.filter(group_id in ^group_ids and group.is_public and is_nil(group.archived_at))
    |> Ash.read!(authorize?: false)
  end

  defp outcome(watch, rsvps, history) do
    rsvped = Map.get(rsvps, pair(watch), [])

    cond do
      MembershipHistory.join_after(history, pair(watch), watch.inserted_at) -> :joined
      Enum.any?(rsvped, &DateTime.after?(&1, watch.inserted_at)) -> :rsvped
      true -> :watching
    end
  end

  defp pair(row), do: MembershipHistory.pair(row)

  defp people(days, from, until) do
    days
    |> Enum.filter(fn %{day: day} ->
      not Date.before?(day, from) and (is_nil(until) or Date.before?(day, until))
    end)
    |> distinct(& &1.user_id)
  end

  defp distinct(rows, by), do: rows |> Enum.uniq_by(by) |> length()

  defp covered?(nil, _day), do: false
  defp covered?(first_day, day), do: not Date.after?(first_day, day)
end
