defmodule Huddlz.Test.Helpers.HuddlTime do
  @moduledoc "Lets time pass until a huddl is a given while away."

  import Ecto.Query, only: [from: 2]

  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.HuddlAttendee
  alias Huddlz.Repo

  @units %{"minute" => 1, "hour" => 60, "day" => 1440, "week" => 10_080}

  @doc "`2, \"hours\"` as a number of minutes."
  def minutes(count, unit), do: count * Map.fetch!(@units, String.trim_trailing(unit, "s"))

  @doc """
  Moves the huddl so that the time `minutes` before it came a moment ago. What
  happened before, such as an RSVP, moves into the past with it.

  Reminders say "today" and "tomorrow" in the huddl's time zone, so the huddl is
  put where it is midday now: the words don't depend on when the tests run.
  """
  def arrive(huddl, minutes) do
    now = DateTime.utc_now()
    starts_at = DateTime.add(now, minutes * 60 - 30, :second)
    passed = max(DateTime.diff(huddl.starts_at, starts_at, :second), 0)
    earlier = &DateTime.add(&1, -passed, :second)

    from(a in HuddlAttendee,
      where: a.huddl_id == ^huddl.id,
      update: [set: [rsvped_at: datetime_add(a.rsvped_at, ^(-passed), "second")]]
    )
    |> Repo.update_all([])

    Huddl
    |> Ash.get!(huddl.id, action: :read_for_group_lifecycle, authorize?: false)
    |> then(
      &Ash.Seed.update!(&1, %{
        starts_at: starts_at,
        ends_at: DateTime.add(starts_at, 1, :hour),
        reminded_at: earlier.(&1.reminded_at),
        time_zone: midday_zone(now)
      })
    )
  end

  # Zones named "Etc/GMT+5" are five hours behind UTC.
  defp midday_zone(%DateTime{hour: 12}), do: "Etc/UTC"
  defp midday_zone(%DateTime{hour: hour}) when hour > 12, do: "Etc/GMT+#{hour - 12}"
  defp midday_zone(%DateTime{hour: hour}), do: "Etc/GMT-#{12 - hour}"
end
