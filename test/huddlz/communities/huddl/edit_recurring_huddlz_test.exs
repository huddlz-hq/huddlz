defmodule Huddlz.Communities.Huddl.Changes.EditRecurringHuddlzTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.GeneratedDate
  alias Huddlz.Communities.Huddl.RecurrenceHelper
  alias Huddlz.Communities.HuddlAttendee
  alias Huddlz.Communities.HuddlTemplate
  alias Huddlz.Generator

  # Builds a recurring series: a source huddl linked to a weekly template plus
  # its generated future instances. `is_public` controls whether the group (and
  # therefore every instance) is private — the bug only surfaces for private
  # series, where the old actor-less read could not see the instances.
  defp build_series(is_public, opts \\ []) do
    owner = Generator.generate(Generator.user())

    group =
      Generator.generate(Generator.group(owner_id: owner.id, is_public: is_public, actor: owner))

    starts_at = opts[:starts_at] || DateTime.add(DateTime.utc_now(), 1, :day)
    ends_at = DateTime.add(starts_at, 1, :hour)

    source =
      Generator.generate(
        Generator.huddl(
          creator_id: owner.id,
          group_id: group.id,
          is_private: not is_public,
          max_attendees: opts[:max_attendees],
          actor: owner
        )
      )

    # Pin the source's start to a known value so the generated cadence is
    # deterministic (weekly from "tomorrow").
    source =
      source
      |> Ash.Changeset.for_update(:update, %{starts_at: starts_at, ends_at: ends_at},
        actor: owner
      )
      |> Ash.update!()

    repeat_until = opts[:repeat_until] || Date.add(Huddlz.Generator.eastern_today(), 15)

    template =
      HuddlTemplate
      |> Ash.Changeset.for_create(
        :create,
        HuddlTemplate.wall_clock_schedule(source)
        |> Map.merge(%{
          group_id: group.id,
          frequency: opts[:frequency] || :weekly,
          repeat_until: repeat_until
        })
      )
      |> Ash.create!(authorize?: false)

    source = Ash.Seed.update!(source, %{huddl_template_id: template.id})

    RecurrenceHelper.generate_huddlz_from_template(template, source)

    %{owner: owner, group: group, source: source, template: template, repeat_until: repeat_until}
  end

  # Counts via the visibility-free read so private instances are included —
  # the primary :read would hide them from this actor-less query, masking the
  # very duplication the test checks for.
  defp future_instances(huddl) do
    Huddl
    |> Ash.Query.for_read(:siblings_in_series, %{
      huddl_template_id: huddl.huddl_template_id,
      group_id: huddl.group_id,
      starting_after: huddl.starts_at
    })
    |> Ash.read!(authorize?: false)
  end

  defp edit_all(source, owner, repeat_until, frequency \\ "weekly") do
    Communities.update_huddl!(
      source,
      %{
        title: "Renamed series",
        edit_type: "all",
        repeat_until: repeat_until,
        frequency: frequency
      },
      actor: owner
    )
  end

  defp change!(huddl, changes, owner), do: Communities.update_huddl!(huddl, changes, actor: owner)

  defp local_time(huddl),
    do: huddl.starts_at |> DateTime.shift_zone!(huddl.time_zone) |> DateTime.to_time()

  defp attendee_entries(huddl) do
    HuddlAttendee
    |> Ash.Query.for_read(:by_huddl, %{huddl_id: huddl.id})
    |> Ash.read!(authorize?: false)
  end

  defp waitlist_entries(huddl) do
    HuddlAttendee
    |> Ash.Query.for_read(:waitlist_for_huddl, %{huddl_id: huddl.id})
    |> Ash.read!(authorize?: false)
  end

  defp instance_on(instances, date) do
    Enum.find(instances, &(DateTime.to_date(&1.starts_at) == date))
  end

  test "edit-all on a private series regenerates instances without duplicating them" do
    %{owner: owner, source: source, repeat_until: repeat_until} =
      build_series(false)

    assert length(future_instances(source)) == 2

    edit_all(source, owner, repeat_until)

    # With the visibility-free :siblings_in_series read, the 2 private future
    # instances are found and deleted before regeneration, so the count holds at
    # 2. The old actor-less read found 0 and regenerated on top, doubling to 4.
    assert length(future_instances(source)) == 2
  end

  test "a series titled before titles had to go without links can still be scheduled further" do
    %{owner: owner, source: source, repeat_until: repeat_until} = build_series(true)

    [source | _] =
      for huddl <- [source | future_instances(source)],
          do: Ash.Seed.update!(huddl, %{title: "Practice at example.com"})

    Communities.update_huddl!(
      source,
      %{
        description: "Bring water",
        edit_type: "all",
        repeat_until: Date.add(repeat_until, 7),
        frequency: "weekly"
      },
      actor: owner
    )

    assert [_, _, _] = dates = future_instances(source)
    assert Enum.all?(dates, &(to_string(&1.title) == "Practice at example.com"))
  end

  test "saving the series again supplies a date that was never generated" do
    %{owner: owner, source: source, template: template, repeat_until: repeat_until} =
      build_series(true)

    [missing | _] = Enum.sort_by(future_instances(source), & &1.starts_at, DateTime)
    Ash.destroy!(missing, authorize?: false)
    Repo.delete_all(from d in GeneratedDate, where: d.starts_at == ^missing.starts_at)
    assert length(future_instances(source)) == 1

    Communities.update_huddl!(
      source,
      %{edit_type: "all", repeat_until: repeat_until, frequency: "weekly"},
      actor: owner
    )

    assert missing.starts_at in Enum.map(future_instances(source), & &1.starts_at)
    assert RecurrenceHelper.generation_complete?(template)
  end

  test "renaming a series from its one members-only date leaves the others open" do
    %{owner: owner, source: source, repeat_until: repeat_until} = build_series(true)

    source
    |> change!(%{is_private: true}, owner)
    |> edit_all(owner, repeat_until)

    assert [_, _] = dates = future_instances(source)
    assert Enum.all?(dates, &(to_string(&1.title) == "Renamed series" and not &1.is_private))
  end

  test "a date held online on its own follows when the whole series becomes hybrid" do
    %{owner: owner, group: group, source: source, repeat_until: repeat_until} = build_series(true)
    place = Generator.address_book_location_id(group.id)

    [source, online | _] =
      for huddl <- Enum.sort_by([source | future_instances(source)], & &1.starts_at, DateTime),
          do: change!(huddl, %{event_type: :in_person, group_location_id: place}, owner)

    change!(online, %{event_type: :virtual, virtual_link: "https://example.com/one-off"}, owner)

    link = "https://example.com/every-week"
    edit = %{event_type: :hybrid, virtual_link: link}

    change!(
      source,
      Map.merge(edit, %{edit_type: "all", repeat_until: repeat_until, frequency: "weekly"}),
      owner
    )

    assert [_, _] = dates = future_instances(source)

    for date <- dates do
      assert %{event_type: :hybrid, group_location_id: ^place, virtual_link: ^link} = date
    end
  end

  test "the whole series can change place and time at once" do
    %{owner: owner, group: group, source: source, repeat_until: repeat_until} = build_series(true)
    place = Generator.generate(Generator.group_location(group_id: group.id, actor: owner))
    starts_at = DateTime.add(source.starts_at, 2, :hour)

    change!(
      source,
      %{
        event_type: :in_person,
        group_location_id: place.id,
        date: DateTime.to_date(DateTime.shift_zone!(starts_at, source.time_zone)),
        start_time: DateTime.to_time(DateTime.shift_zone!(starts_at, source.time_zone)),
        duration_minutes: 60,
        edit_type: "all",
        repeat_until: repeat_until,
        frequency: "weekly"
      },
      owner
    )

    source = Communities.get_huddl!(source.id, actor: owner)
    assert source.group_location_id == place.id

    for date <- future_instances(source) do
      assert date.group_location_id == place.id
      assert local_time(date) == local_time(source)
      assert DateTime.diff(date.ends_at, date.starts_at, :minute) == 60
    end
  end

  test "edit-all on a public series regenerates without duplicating" do
    %{owner: owner, source: source, repeat_until: repeat_until} =
      build_series(true)

    assert length(future_instances(source)) == 2

    edit_all(source, owner, repeat_until)

    assert length(future_instances(source)) == 2
  end

  test "reconciliation fills a beginning gap without moving a later RSVP" do
    repeat_until = Date.add(Huddlz.Generator.eastern_today(), 36)

    %{owner: owner, source: source, template: template} =
      build_series(true, repeat_until: repeat_until)

    [first, subscribed | _] =
      future_instances(source)
      |> Enum.sort_by(& &1.starts_at, DateTime)

    attendee = Generator.generate(Generator.user())

    subscribed
    |> Ash.Changeset.for_update(:rsvp, %{}, actor: attendee)
    |> Ash.update!()

    subscribed_date = DateTime.to_date(subscribed.starts_at)
    Ash.destroy!(first, authorize?: false)

    assert :ok = RecurrenceHelper.reconcile_future_instances(source, template, owner)

    reconciled =
      future_instances(source)
      |> Enum.sort_by(& &1.starts_at, DateTime)

    occurrence = instance_on(reconciled, subscribed_date)

    assert occurrence.id == subscribed.id
    assert Enum.any?(attendee_entries(occurrence), &(&1.user_id == attendee.id))
  end

  test "reconciliation fills a middle gap without moving RSVPs or waitlist entries" do
    repeat_until = Date.add(Huddlz.Generator.eastern_today(), 36)

    %{owner: owner, source: source, template: template} =
      build_series(true, repeat_until: repeat_until, max_attendees: 1)

    [_first, gap, subscribed | _] =
      future_instances(source)
      |> Enum.sort_by(& &1.starts_at, DateTime)

    attendee = Generator.generate(Generator.user())
    waitlister = Generator.generate(Generator.user())

    subscribed
    |> Ash.Changeset.for_update(:rsvp, %{}, actor: attendee)
    |> Ash.update!()

    subscribed
    |> Ash.reload!()
    |> Ash.Changeset.for_update(:join_waitlist, %{}, actor: waitlister)
    |> Ash.update!()

    subscribed_date = DateTime.to_date(subscribed.starts_at)
    Ash.destroy!(gap, authorize?: false)

    assert :ok = RecurrenceHelper.reconcile_future_instances(source, template, owner)

    reconciled =
      future_instances(source)
      |> Enum.sort_by(& &1.starts_at, DateTime)

    occurrence = instance_on(reconciled, subscribed_date)

    assert occurrence.id == subscribed.id

    assert Enum.any?(
             attendee_entries(occurrence),
             &(&1.user_id == attendee.id and is_nil(&1.waitlisted_at))
           )

    assert Enum.any?(
             waitlist_entries(occurrence),
             &(&1.user_id == waitlister.id and not is_nil(&1.waitlisted_at))
           )
  end

  test "edit-all preserves monthly cadence and RSVPs across short months" do
    repeat_until = ~D[2028-05-01]

    %{owner: owner, source: source} =
      build_series(true,
        starts_at: ~U[2028-01-31 18:30:00Z],
        repeat_until: repeat_until,
        frequency: :monthly
      )

    instances =
      future_instances(source)
      |> Enum.sort_by(& &1.starts_at, DateTime)

    assert Enum.map(instances, &DateTime.to_date(&1.starts_at)) == [
             ~D[2028-02-29],
             ~D[2028-03-31],
             ~D[2028-04-30]
           ]

    march = instance_on(instances, ~D[2028-03-31])
    attendee = Generator.generate(Generator.user())

    march
    |> Ash.Changeset.for_update(:rsvp, %{}, actor: attendee)
    |> Ash.update!()

    edit_all(source, owner, repeat_until, "monthly")

    reconciled =
      future_instances(source)
      |> Enum.sort_by(& &1.starts_at, DateTime)

    assert Enum.map(reconciled, &DateTime.to_date(&1.starts_at)) == [
             ~D[2028-02-29],
             ~D[2028-03-31],
             ~D[2028-04-30]
           ]

    reconciled_march = instance_on(reconciled, ~D[2028-03-31])
    assert reconciled_march.id == march.id
    assert Enum.any?(attendee_entries(reconciled_march), &(&1.user_id == attendee.id))
  end

  test "editing the time from February retains month ends and occurrence identity" do
    %{owner: owner, source: source} =
      build_series(true,
        starts_at: ~U[2028-01-31 18:30:00Z],
        repeat_until: ~D[2028-05-01],
        frequency: :monthly
      )

    instances = future_instances(source)
    february = instance_on(instances, ~D[2028-02-29])

    Communities.update_huddl!(
      february,
      %{
        edit_type: "all",
        frequency: "monthly",
        repeat_until: ~D[2028-05-01],
        starts_at: ~U[2028-02-29 20:30:00Z],
        ends_at: ~U[2028-02-29 22:30:00Z]
      },
      actor: owner
    )

    reconciled = future_instances(source)
    assert Enum.sort(Enum.map(reconciled, & &1.id)) == Enum.sort(Enum.map(instances, & &1.id))

    assert Enum.sort(Enum.map(reconciled, & &1.starts_at), DateTime) == [
             ~U[2028-02-29 20:30:00Z],
             ~U[2028-03-31 19:30:00Z],
             ~U[2028-04-30 19:30:00Z]
           ]

    assert Enum.all?(reconciled, &(DateTime.diff(&1.ends_at, &1.starts_at) == 7200))
  end

  test "a later monthly time edit does not validate earlier daylight-saving gaps" do
    %{owner: owner, source: source} =
      build_series(true,
        starts_at: ~U[2028-01-12 18:30:00Z],
        repeat_until: ~D[2028-06-01],
        frequency: :monthly
      )

    april = instance_on(future_instances(source), ~D[2028-04-12])

    Communities.update_huddl!(
      april,
      %{
        edit_type: "all",
        frequency: "monthly",
        repeat_until: ~D[2028-06-01],
        starts_at: ~U[2028-04-12 06:30:00Z],
        ends_at: ~U[2028-04-12 07:30:00Z]
      },
      actor: owner
    )

    [may] = future_instances(april)
    assert may.starts_at == ~U[2028-05-12 06:30:00Z]
  end

  test "explicitly moving February to a new date selects a new monthly day" do
    %{owner: owner, source: source} =
      build_series(true,
        starts_at: ~U[2028-01-31 18:30:00Z],
        repeat_until: ~D[2028-05-01],
        frequency: :monthly
      )

    february = instance_on(future_instances(source), ~D[2028-02-29])

    Communities.update_huddl!(
      february,
      %{
        edit_type: "all",
        frequency: "monthly",
        repeat_until: ~D[2028-05-01],
        starts_at: ~U[2028-02-20 18:30:00Z],
        ends_at: ~U[2028-02-20 19:30:00Z]
      },
      actor: owner
    )

    assert source
           |> future_instances()
           |> Enum.map(&DateTime.to_date(&1.starts_at))
           |> Enum.sort(Date) == [~D[2028-02-20], ~D[2028-03-20], ~D[2028-04-20]]
  end

  test "extending a shortened series creates a new active occurrence for a cancelled date" do
    original_repeat_until = Date.add(Huddlz.Generator.eastern_today(), 36)

    %{owner: owner, source: source} =
      build_series(true, repeat_until: original_repeat_until)

    dropped =
      source
      |> future_instances()
      |> Enum.max_by(& &1.starts_at, DateTime)

    shortened_source = edit_all(source, owner, Date.add(Huddlz.Generator.eastern_today(), 16))

    assert %{cancelled_at: %DateTime{}} = Communities.get_huddl!(dropped.id, actor: owner)

    edit_all(shortened_source, owner, original_repeat_until)

    restored_date = DateTime.to_date(dropped.starts_at)

    restored =
      source
      |> future_instances()
      |> Enum.filter(&(DateTime.to_date(&1.starts_at) == restored_date))

    assert Enum.any?(restored, &(&1.id == dropped.id and Huddl.cancelled?(&1)))

    assert Enum.any?(
             restored,
             &(&1.id != dropped.id and not Huddl.cancelled?(&1))
           )
  end
end
