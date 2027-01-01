defmodule Huddlz.Admin.PlatformStats do
  @moduledoc """
  The figures behind the admin overview, for a chosen period. Reached
  through `Huddlz.Admin.platform_overview/2`, which lets only
  administrators in; the reads here trust that boundary. The actor is
  passed along so group and huddl reads follow the administrator's ordinary
  visibility. Private-group analytics additionally require an owner or
  organizer role, as on the group's overview. The Copies panel is the explicit
  ADR-0004 exception: it returns platform-wide aggregate counts only.

  Every definition is the organizer overview's (`Huddlz.Communities.GroupStats`)
  so a number means the same thing on `/admin` and on a group's page:
  RSVPs are the rows still standing, huddlz held are published huddlz
  that ended, and the show rate is turnout divided by RSVPs across the
  counted huddlz. The platform has no single time zone, so buckets and
  "today" run on UTC days.

  People are confirmed accounts that haven't been deleted. Active people are the distinct people
  with an `Huddlz.Accounts.ActiveDay` in the period; measurement began
  on the separately recorded collection date. Figures say so rather than
  compare against days nobody measured.
  """

  require Ash.Query

  alias Huddlz.Accounts.{ActiveDay, UsageMeasurement, User}
  alias Huddlz.Admin.{CopyStats, DropInStats, WatchStats}
  alias Huddlz.Communities.{Group, Huddl, Periods, RsvpMoment}

  # A day more than the page shows, so its last date is whole in every time zone.
  @coming_up_days 31
  @active_groups_limit 8

  @doc """
  Overview figures for the platform over a period.

    * `starts_on`, `ends_on`, `unit`, `buckets` — the UTC dates covered, and
      the weeks, fortnights or months they are charted by. Every `over_time`
      below has one number per bucket, nil where nobody measured yet
    * `people` — confirmed accounts now; how many of the confirmed signed up
      (`joined`) and deleted their account (`deleted`) in the period and the
      one before, and over time. Estimated sign-up dates are left out of `joined`, which has a
      `previous` only when every date since then was recorded
    * `active` — distinct people who used huddlz on a day in the period,
      the count for the period before (nil unless measurement covers all
      of it), over time, and the first measured day
    * `groups` — live groups now, how many started in the period, and how
      many held a huddl in it
    * `held` — huddlz held in the period, in the one before and over time,
      and how many were cancelled
    * `rsvps` — RSVPs made in the period, and the count before
    * `turnout` — the past huddlz of the period: how many were counted,
      skipped or never answered, and the show rate over the counted ones
      (nil without counts)
    * `active_groups` — the groups with the most RSVPs for huddlz held in the period,
      each with huddlz held, RSVPs, show rate (nil when never counted)
      and members; then how many live groups held nothing and how many
      of those never held a huddl at all
    * `coming_up` — the huddlz of the next 31 days, soonest first, each with
      its group and RSVPs so far
    * `drop_ins` — RSVPs from people who had not joined the hosting group
      and what followed; see `Huddlz.Admin.DropInStats`
    * `watch` — how many people open and use their Neighborhood watch; see
      `Huddlz.Admin.WatchStats`
    * `copies` — huddlz organizers created by copying another huddl; see
      `Huddlz.Admin.CopyStats`
  """
  def compute(period, actor, now \\ DateTime.utc_now()) do
    window = now |> Periods.calendar_window(Periods.spec(period)) |> Map.put(:actor, actor)

    groups = groups(actor)
    window = Map.put(window, :group_ids, Enum.map(groups, & &1.id))
    huddl_groups = visible_huddlz(window)
    window = Map.merge(window, %{huddl_ids: Map.keys(huddl_groups), huddl_groups: huddl_groups})
    ended = ended_huddlz(window)
    rsvps = standing_rsvps(window)

    %{
      starts_on: DateTime.to_date(window.start),
      ends_on: DateTime.to_date(now),
      unit: window.spec.growth,
      buckets: window.buckets,
      people: people(window),
      active: active_people(window),
      groups: group_figures(groups, ended, window),
      held: held(ended, window),
      rsvps: rsvps |> Enum.map(& &1.rsvped_at) |> counted(window),
      turnout: turnout(ended, window),
      active_groups: active_groups(groups, ended, window),
      coming_up: coming_up(window),
      drop_ins: DropInStats.compute(rsvps, window),
      watch: WatchStats.compute(rsvps, window),
      copies: CopyStats.compute(window)
    }
  end

  # Times counted in the period, in the one before, and per bucket.
  defp counted(times, %{start: start, previous_start: previous_start, now: now, edges: edges}) do
    %{
      count: Enum.count(times, &Periods.within?(&1, start, now)),
      previous: Enum.count(times, &Periods.within?(&1, previous_start, start)),
      over_time: Periods.per_bucket(times, edges)
    }
  end

  # Before measuring began the figures are unknown, not zero. Measuring starts
  # partway through its first date, so only later dates can begin a completely
  # measured previous period.
  defp measured(figures, nil, _window), do: Map.put(figures, :measured_from, nil)

  defp measured(figures, from, %{previous_start: previous_start, edges: [_first | ends]}) do
    complete? = previous_start |> DateTime.to_date() |> Date.after?(from)

    Map.merge(figures, %{
      measured_from: from,
      previous: if(complete?, do: figures.previous),
      over_time:
        Enum.zip_with(figures.over_time, ends, fn count, bucket_end ->
          if not Date.before?(last_day(bucket_end), from), do: count
        end)
    })
  end

  defp last_day(until), do: until |> DateTime.add(-1, :second) |> DateTime.to_date()

  defp people(window) do
    accounts =
      User
      |> Ash.Query.filter(not is_nil(confirmed_at))
      |> Ash.Query.select([:inserted_at, :signup_date_source, :deleted_at])
      |> Ash.read!(authorize?: false)

    {recorded, estimated} = Enum.split_with(accounts, &(&1.signup_date_source == :recorded))
    deleted = for %{deleted_at: %DateTime{} = at} <- accounts, do: at
    estimates = Enum.map(estimated, &DateTime.to_date(&1.inserted_at))

    %{
      count: length(accounts) - length(deleted),
      estimated: length(estimated),
      # Whoever signed up before recording began has an estimated date, never
      # earlier than the real one. So nobody is missing after the last estimate.
      joined:
        recorded
        |> Enum.map(& &1.inserted_at)
        |> counted(window)
        |> measured(Enum.max(estimates, Date, fn -> nil end), window),
      deleted: counted(deleted, window)
    }
  end

  # One row per person per UTC day; a figure is the distinct people among
  # the rows on its dates.
  defp active_people(%{start: start, previous_start: previous_start, now: now} = window) do
    since = DateTime.to_date(previous_start)

    rows =
      ActiveDay
      |> Ash.Query.filter(day >= ^since)
      |> Ash.Query.select([:user_id, :day])
      |> Ash.read!(authorize?: false)

    measured(
      %{
        count: active_between(rows, start, now),
        previous: active_between(rows, previous_start, start),
        over_time:
          window.edges
          |> Enum.chunk_every(2, 1, :discard)
          |> Enum.map(fn [from, to] -> active_between(rows, from, to) end)
      },
      Ash.read_one!(UsageMeasurement, authorize?: false).started_on,
      window
    )
  end

  defp active_between(rows, from, to) do
    days = Date.range(DateTime.to_date(from), last_day(to))
    for(%{day: day, user_id: id} <- rows, day in days, uniq: true, do: id) |> length()
  end

  defp groups(actor) do
    Group
    |> Ash.Query.for_read(:read_with_archived, %{}, actor: actor)
    |> Ash.Query.filter(
      is_public == true or owner_id == ^actor.id or
        exists(group_members, user_id == ^actor.id and role == :organizer)
    )
    |> Ash.Query.select([:id, :name, :slug, :created_at, :archived_at])
    |> Ash.Query.load(:member_count)
    |> Ash.read!(actor: actor)
  end

  defp group_figures(groups, ended, %{start: start, now: now}) do
    held_by = ended |> held_in(start, now) |> Enum.map(& &1.group_id) |> Enum.uniq()

    %{
      count: Enum.count(groups, &is_nil(&1.archived_at)),
      started: Enum.count(groups, &Periods.within?(&1.created_at, start, now)),
      held: length(held_by)
    }
  end

  # Every huddl that has ended, cancelled ones included, with the fields
  # the period figures and the group ranking need.
  defp ended_huddlz(%{now: now, actor: actor, group_ids: group_ids}) do
    Huddl
    |> Ash.Query.filter(group_id in ^group_ids and ends_at < ^now and published)
    |> Ash.Query.select([
      :id,
      :group_id,
      :ends_at,
      :cancelled_at,
      :turnout_in_room,
      :turnout_on_call,
      :turnout_recorded_at,
      :turnout_skipped_at
    ])
    |> Ash.Query.load(:rsvp_count)
    |> Ash.read!(authorize?: false, actor: actor)
  end

  defp held?(huddl), do: not Huddl.cancelled?(huddl)

  defp held_in(ended, from, to),
    do: Enum.filter(ended, &(held?(&1) and Periods.within?(&1.ends_at, from, to)))

  defp held(ended, window) do
    {held, cancelled} = Enum.split_with(ended, &held?/1)

    held
    |> Enum.map(& &1.ends_at)
    |> counted(window)
    |> Map.put(
      :cancelled,
      Enum.count(cancelled, &Periods.within?(&1.ends_at, window.start, window.now))
    )
  end

  # The huddlz the administrator can see, each with its group.
  defp visible_huddlz(%{actor: actor, group_ids: group_ids}) do
    Huddl
    |> Ash.Query.filter(group_id in ^group_ids)
    |> Ash.Query.select([:id, :group_id])
    |> Ash.read!(actor: actor)
    |> Map.new(&{&1.id, &1.group_id})
  end

  # RSVPs still standing, made since the previous period began, each with
  # who made it, the huddl, and the group the huddl belongs to. A waitlist
  # spot is made when it is promoted, as on a group's overview.
  defp standing_rsvps(%{previous_start: since, huddl_ids: huddl_ids, huddl_groups: groups}) do
    {:huddlz, huddl_ids}
    |> RsvpMoment.standing_since(since)
    |> Enum.map(
      &%{
        rsvped_at: &1.at,
        user_id: &1.user_id,
        huddl_id: &1.huddl_id,
        group_id: Map.fetch!(groups, &1.huddl_id)
      }
    )
  end

  defp turnout(ended, %{start: start, now: now}) do
    {counted, rest} = ended |> held_in(start, now) |> Enum.split_with(&counted?/1)
    {skipped, unanswered} = Enum.split_with(rest, &(not is_nil(&1.turnout_skipped_at)))

    %{
      counted: length(counted),
      skipped: length(skipped),
      unanswered: length(unanswered),
      show_rate: show_rate(counted)
    }
  end

  defp counted?(huddl), do: not is_nil(huddl.turnout_recorded_at)

  defp turnout_total(huddl), do: (huddl.turnout_in_room || 0) + (huddl.turnout_on_call || 0)

  # Everyone who came out of everyone who RSVPd, across the counted huddlz.
  defp show_rate(counted) do
    case counted |> Enum.map(& &1.rsvp_count) |> Enum.sum() do
      0 -> nil
      rsvps -> round(Enum.sum(Enum.map(counted, &turnout_total/1)) * 100 / rsvps)
    end
  end

  # Groups ranked by RSVPs for huddlz held in the period, then by how many
  # huddlz they held. RSVP dates do not affect this ranking.
  defp active_groups(groups, ended, %{start: start, now: now}) do
    held = ended |> held_in(start, now) |> Enum.group_by(& &1.group_id)

    ever_held = ended |> Enum.filter(&held?/1) |> Enum.map(& &1.group_id) |> MapSet.new()

    ranked =
      groups
      |> Enum.map(fn group ->
        huddlz = Map.get(held, group.id, [])

        %{
          id: group.id,
          name: group.name,
          slug: group.slug,
          held: length(huddlz),
          rsvps: Enum.sum(Enum.map(huddlz, & &1.rsvp_count)),
          show_rate: huddlz |> Enum.filter(&counted?/1) |> show_rate(),
          members: group.member_count
        }
      end)
      |> Enum.filter(&(&1.held > 0))
      |> Enum.sort_by(&{-&1.rsvps, -&1.held, String.downcase(to_string(&1.name))})

    quiet = Enum.filter(groups, &(is_nil(&1.archived_at) and not Map.has_key?(held, &1.id)))

    %{
      groups: Enum.take(ranked, @active_groups_limit),
      ranked: length(ranked),
      quiet: length(quiet),
      never_held: Enum.count(quiet, &(not MapSet.member?(ever_held, &1.id)))
    }
  end

  defp coming_up(%{now: now, actor: actor, group_ids: group_ids}) do
    until = DateTime.add(now, @coming_up_days, :day)

    Huddl
    |> Ash.Query.filter(
      group_id in ^group_ids and published and not cancelled and
        starts_at >= ^now and starts_at < ^until
    )
    |> Ash.Query.sort(starts_at: :asc)
    |> Ash.Query.select([:id, :title, :starts_at, :time_zone, :max_attendees, :group_id])
    |> Ash.Query.load([:rsvp_count, group: Ash.Query.select(Group, [:name, :slug])])
    |> Ash.read!(authorize?: false, actor: actor)
  end
end
