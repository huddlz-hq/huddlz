defmodule Huddlz.Communities.Huddl.Changes.EditRecurringHuddlzTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.GeneratedDate
  alias Huddlz.Communities.Huddl.RecurrenceHelper
  alias Huddlz.Communities.HuddlAttendee
  alias Huddlz.Communities.HuddlCoverImage
  alias Huddlz.Communities.HuddlTemplate
  alias Huddlz.Generator
  alias Huddlz.Storage.Local

  # Builds a recurring series: a source huddl linked to a weekly template plus
  # its generated future instances. `is_public` controls whether the group (and
  # therefore every instance) is private — the bug only surfaces for private
  # series, where the old actor-less read could not see the instances.
  defp build_series(is_public, opts \\ []) do
    owner = Generator.generate(Generator.user())

    group =
      Generator.generate(Generator.group(owner_id: owner.id, is_public: is_public, actor: owner))

    # Around noon, so that no test crosses midnight when it shifts the time.
    starts_at =
      opts[:starts_at] || DateTime.new!(Date.add(Generator.eastern_today(), 1), ~T[17:00:00])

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

  defp reschedule!(source, starts_at, repeat_until, owner, frequency \\ "weekly") do
    change!(
      source,
      Map.merge(
        %{starts_at: starts_at, ends_at: DateTime.add(starts_at, 1, :hour)},
        %{edit_type: "all", repeat_until: repeat_until, frequency: frequency}
      ),
      owner
    )
  end

  defp shifted(starts_at, hours) do
    %{
      starts_at: DateTime.add(starts_at, hours, :hour),
      ends_at: DateTime.add(starts_at, hours + 1, :hour)
    }
  end

  # The later dates that are on, in order.
  defp on(source) do
    source
    |> future_instances()
    |> Enum.reject(&Huddl.cancelled?/1)
    |> Enum.sort_by(& &1.starts_at, DateTime)
  end

  # Keeps the time on the clock across a daylight-saving change.
  defp weeks_after(starts_at, weeks) do
    starts_at
    |> DateTime.shift_zone!("America/New_York")
    |> DateTime.shift(week: weeks)
    |> DateTime.shift_zone!("Etc/UTC")
  end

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

  test "a new cover that can't be saved leaves the drafts a shorter series would drop" do
    owner = Generator.generate(Generator.user())
    group = Generator.generate(Generator.group(owner_id: owner.id, actor: owner))
    today = Generator.eastern_today()

    source =
      Generator.generate(
        Generator.huddl(
          group_id: group.id,
          actor: owner,
          draft: true,
          date: Date.add(today, 1),
          is_recurring: true,
          frequency: "weekly",
          repeat_until: Date.add(today, 15)
        )
      )

    Oban.drain_queue(queue: :default)
    [_kept, dropped] = Enum.sort_by(future_instances(source), & &1.starts_at, DateTime)
    path = "/uploads/huddl_cover_images/#{dropped.id}/own.jpg"
    on_exit(fn -> File.rm_rf!("priv/static/uploads/huddl_cover_images/#{dropped.id}") end)
    {:ok, _} = Local.put("test/fixtures/test_image.jpg", path, "image/jpeg")

    cover = %{
      filename: "own.jpg",
      content_type: "image/jpeg",
      size_bytes: 1,
      storage_path: path,
      thumbnail_path: path
    }

    Communities.create_huddl_cover_image!(Map.put(cover, :huddl_id, dropped.id), actor: owner)

    new_cover =
      HuddlCoverImage
      |> Ash.Changeset.for_create(
        :create_pending,
        %{cover | storage_path: "#{path}.new"} |> Map.put(:group_id, group.id),
        actor: owner
      )
      |> Ash.create!()

    Mox.stub(Huddlz.MockStorage, :copy, fn _source, _path, _type -> {:error, :down} end)

    assert {:error, _} =
             Communities.update_huddl(
               source,
               %{edit_type: "all", repeat_until: Date.add(today, 8), frequency: "weekly"},
               private_arguments: %{pending_image_id: new_cover.id},
               actor: owner
             )

    assert length(future_instances(source)) == 2
    assert Local.exists?(path)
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

  test "moving to a place in another time zone keeps the time the edit asks for" do
    %{owner: owner, group: group, source: source, repeat_until: repeat_until} =
      build_series(true,
        starts_at: DateTime.new!(Date.add(Generator.eastern_today(), 1), ~T[22:00:00])
      )

    place = Generator.generate(Generator.group_location(group_id: group.id, actor: owner))
    assert place.time_zone == "America/Chicago"

    # An hour earlier on the clock is the same moment in Chicago.
    change!(
      source,
      %{
        event_type: :in_person,
        group_location_id: place.id,
        date: DateTime.to_date(source.starts_at),
        start_time: Time.add(local_time(source), -1, :hour),
        duration_minutes: 30,
        edit_type: "all",
        repeat_until: repeat_until,
        frequency: "weekly"
      },
      owner
    )

    assert [_, _] = dates = future_instances(source)

    for date <- dates do
      assert local_time(date) == Time.add(local_time(source), -1, :hour)
      assert DateTime.diff(date.ends_at, date.starts_at, :minute) == 30
    end
  end

  test "moving to a place where it is already the next day adds no dates" do
    owner = Generator.generate(Generator.user())
    zone = "America/Los_Angeles"

    group =
      Generator.generate(Generator.group(owner_id: owner.id, time_zone: zone, actor: owner))

    source =
      Oban.Testing.with_testing_mode(:inline, fn ->
        Generator.generate(
          Generator.huddl(
            group_id: group.id,
            event_type: :virtual,
            virtual_link: "https://example.com/late",
            date: ~D[2030-06-02],
            start_time: ~T[21:00:00],
            duration_minutes: 60,
            is_recurring: true,
            frequency: "weekly",
            repeat_until: ~D[2030-06-16],
            actor: owner
          )
        )
      end)

    dates = Enum.map(on(source), & &1.id)

    place =
      Generator.generate(
        Generator.group_location(
          group_id: group.id,
          time_zone: "America/New_York",
          actor: owner
        )
      )

    source =
      change!(
        source,
        %{
          event_type: :in_person,
          group_location_id: place.id,
          edit_type: "all",
          repeat_until: ~D[2030-06-16],
          frequency: "weekly"
        },
        owner
      )

    assert length(dates) == 2
    assert Enum.map(on(source), & &1.id) == dates
    assert Enum.all?(on(source), &(local_time(&1) == ~T[21:00:00]))
  end

  describe "a series with one date in another time zone" do
    # Sundays at 9:30 PM in Los Angeles, when it is already Monday in New York.
    setup do
      owner = Generator.generate(Generator.user())

      group =
        Generator.generate(
          Generator.group(owner_id: owner.id, time_zone: "America/Los_Angeles", actor: owner)
        )

      source =
        Oban.Testing.with_testing_mode(:inline, fn ->
          Generator.generate(
            Generator.huddl(
              group_id: group.id,
              event_type: :virtual,
              virtual_link: "https://example.com/late",
              date: ~D[2030-06-02],
              start_time: ~T[21:30:00],
              duration_minutes: 60,
              is_recurring: true,
              frequency: "weekly",
              repeat_until: ~D[2030-06-23],
              actor: owner
            )
          )
        end)

      place =
        Generator.generate(
          Generator.group_location(
            group_id: group.id,
            time_zone: "America/New_York",
            actor: owner
          )
        )

      [second | _] = on(source)
      away = %{event_type: :in_person, group_location_id: place.id}
      %{owner: owner, source: source, second: change!(second, away, owner)}
    end

    defp edit_schedule!(huddl, changes, owner) do
      edit = %{edit_type: "all", repeat_until: ~D[2030-06-23], frequency: "weekly"}
      change!(huddl, Map.merge(edit, changes), owner)
    end

    defp starts(source),
      do:
        for(
          huddl <- on(source),
          do: {HuddlTemplate.wall_clock_schedule(huddl).starts_at_local, huddl.time_zone}
        )

    test "gives each date the new time on its own clock", %{owner: owner, source: source} do
      new_time = %{date: ~D[2030-06-02], start_time: ~T[22:30:00], duration_minutes: 60}

      assert source |> edit_schedule!(new_time, owner) |> starts() == [
               {~N[2030-06-09 22:30:00], "America/New_York"},
               {~N[2030-06-16 22:30:00], "America/Los_Angeles"},
               {~N[2030-06-23 22:30:00], "America/Los_Angeles"}
             ]
    end

    test "moves each date to the new day on its own clock", %{owner: owner, source: source} do
      new_day = %{date: ~D[2030-06-01], start_time: ~T[21:30:00], duration_minutes: 60}

      assert source |> edit_schedule!(new_day, owner) |> starts() == [
               {~N[2030-06-08 21:30:00], "America/New_York"},
               {~N[2030-06-15 21:30:00], "America/Los_Angeles"},
               {~N[2030-06-22 21:30:00], "America/Los_Angeles"}
             ]
    end

    test "adds dates like the one being edited on its clock", %{owner: owner, second: second} do
      longer = %{repeat_until: ~D[2030-06-30]}

      assert second |> edit_schedule!(longer, owner) |> starts() |> List.last() ==
               {~N[2030-06-30 21:30:00], "America/New_York"}
    end
  end

  test "a new place and a shorter length also reach a date in another time zone" do
    %{owner: owner, group: group, source: source, repeat_until: repeat_until} = build_series(true)

    [away, new] =
      for zone <- ["America/New_York", "America/Chicago"] do
        Generator.generate(
          Generator.group_location(group_id: group.id, time_zone: zone, actor: owner)
        )
      end

    home = Generator.generate(Generator.group_location(group_id: group.id, actor: owner))
    edit = %{edit_type: "all", repeat_until: repeat_until, frequency: "weekly"}
    at_home = %{event_type: :in_person, group_location_id: home.id}
    source = change!(source, Map.merge(edit, at_home), owner)
    [second, _third] = on(source)
    second = change!(second, %{group_location_id: away.id}, owner)

    shorter = %{group_location_id: new.id, ends_at: DateTime.add(source.starts_at, 30, :minute)}
    source = change!(source, Map.merge(edit, shorter), owner)

    assert [%{starts_at: starts_at}, _third] = dates = on(source)
    assert starts_at == second.starts_at

    for date <- dates do
      assert date.group_location_id == new.id
      assert DateTime.diff(date.ends_at, date.starts_at, :minute) == 30
    end
  end

  test "changing the time of a series that was shortened and extended again cancels nothing" do
    %{owner: owner, source: source, repeat_until: repeat_until} = build_series(true)
    source = edit_all(source, owner, Date.add(repeat_until, -7))
    source = edit_all(source, owner, repeat_until)

    going =
      for date <- on(source), attendee = Generator.generate(Generator.user()) do
        Communities.rsvp_huddl!(date, actor: attendee)
        date.id
      end

    assert length(going) == 2
    source = reschedule!(source, DateTime.add(source.starts_at, 1, :hour), repeat_until, owner)
    assert Enum.map(on(source), & &1.id) == going
  end

  test "an earlier time for the series keeps a replaced date that was moved" do
    %{owner: owner, source: source, repeat_until: repeat_until} = build_series(true)
    source = edit_all(source, owner, Date.add(repeat_until, -7))
    source = edit_all(source, owner, repeat_until)
    [second, third] = on(source)
    change!(third, shifted(third.starts_at, -24), owner)

    second = reschedule!(second, DateTime.add(second.starts_at, -1, :hour), repeat_until, owner)

    assert Enum.map(on(second), & &1.id) == [third.id]
  end

  test "adding dates from a date moved onto a later day doesn't fill that day twice" do
    %{owner: owner, source: source, repeat_until: repeat_until} = build_series(true)
    last = List.last(on(source))
    moved = change!(last, shifted(last.starts_at, 7 * 24 - 1), owner)

    edit_all(moved, owner, Date.add(repeat_until, 14))

    assert Enum.map(on(moved), & &1.starts_at) == [weeks_after(source.starts_at, 4)]
  end

  test "a new time set from a date that was moved earlier adds no date in its old place" do
    %{owner: owner, source: source, repeat_until: repeat_until} = build_series(true)
    [second, third] = on(source)
    second = change!(second, shifted(second.starts_at, -48), owner)

    second = reschedule!(second, DateTime.add(second.starts_at, 1, :hour), repeat_until, owner)

    assert [%{id: id, starts_at: starts_at}] = on(second)
    assert {id, starts_at} == {third.id, DateTime.add(third.starts_at, 1, :hour)}
  end

  test "a new day also moves a date that shares its day with another one" do
    %{owner: owner, source: source} = build_series(true)
    [second, third] = on(source)
    change!(second, shifted(second.starts_at, 7 * 24 - 2), owner)

    next_day = DateTime.add(source.starts_at, 1, :day)
    source = reschedule!(source, next_day, Date.add(DateTime.to_date(next_day), 14), owner)

    assert Enum.map(on(source), &{&1.id, &1.starts_at}) ==
             [{second.id, weeks_after(next_day, 1)}, {third.id, weeks_after(next_day, 2)}]
  end

  test "putting the edited date back on schedule puts every date back" do
    %{owner: owner, source: source, repeat_until: repeat_until} = build_series(true)
    usual = source.starts_at
    [second, _third] = on(source)
    change!(second, shifted(second.starts_at, 2), owner)
    source = change!(source, shifted(usual, 1), owner)

    reschedule!(source, usual, repeat_until, owner)

    assert Enum.map(on(source), & &1.starts_at) == [second.starts_at, weeks_after(usual, 2)]
  end

  test "adding dates skips a day that already has one" do
    %{owner: owner, source: source, repeat_until: repeat_until} = build_series(true)
    last = List.last(on(source))
    change!(last, shifted(last.starts_at, 7 * 24), owner)

    edit_all(source, owner, Date.add(repeat_until, 7))

    assert Enum.map(on(source), & &1.starts_at) ==
             [weeks_after(source.starts_at, 1), weeks_after(source.starts_at, 3)]
  end

  test "a monthly date before the one whose time changed isn't added again" do
    %{owner: owner, source: source, repeat_until: repeat_until} =
      build_series(true,
        starts_at: ~U[2028-01-20 18:30:00Z],
        repeat_until: ~D[2028-05-01],
        frequency: :monthly
      )

    [february, march, _april] = on(source)
    reschedule!(march, DateTime.add(march.starts_at, 1, :hour), repeat_until, owner, "monthly")

    edit_all(source, owner, repeat_until, "monthly")

    assert [%{id: id, starts_at: starts_at}, _march, _april] = on(source)
    assert {id, starts_at} == {february.id, february.starts_at}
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

    %{owner: owner, source: source} =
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

    edit_all(source, owner, repeat_until)

    reconciled =
      future_instances(source)
      |> Enum.sort_by(& &1.starts_at, DateTime)

    occurrence = instance_on(reconciled, subscribed_date)

    assert occurrence.id == subscribed.id
    assert Enum.any?(attendee_entries(occurrence), &(&1.user_id == attendee.id))
  end

  test "reconciliation fills a middle gap without moving RSVPs or waitlist entries" do
    repeat_until = Date.add(Huddlz.Generator.eastern_today(), 36)

    %{owner: owner, source: source} =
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

    edit_all(source, owner, repeat_until)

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
