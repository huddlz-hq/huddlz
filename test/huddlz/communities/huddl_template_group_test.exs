defmodule Huddlz.Communities.HuddlTemplateGroupTest do
  @moduledoc """
  A recurring series belongs to one group. Its schedule is read, posted and
  changed only for that group.
  """

  use Huddlz.DataCase, async: true

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.RecurrenceHelper
  alias Huddlz.Communities.HuddlTemplate
  alias Huddlz.Communities.SocialPost
  alias Huddlz.Communities.Workers.RegenerateRecurringSeries

  require Ash.Query

  @schedule [:repeat_until, :interval, :unit, :starts_at_local, :ends_at_local, :time_zone]

  describe "a series and its group" do
    test "a new series belongs to the group of the huddl that starts it" do
      %{group: group, first: first, template: template} = weekly_series()

      assert template.group_id == group.id

      assert Enum.all?(
               RecurrenceHelper.future_instances(first),
               &(&1.group_id == group.id and &1.huddl_template_id == template.id)
             )
    end

    test "a huddl is never created into another group's series" do
      %{template: template} = weekly_series()
      %{owner: owner, group: group} = owned_group()
      starts_at = DateTime.add(DateTime.utc_now(), 3, :day)

      assert {:error, %Ash.Error.Invalid{}} =
               Huddl
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   title: "Lunchtime check-in",
                   group_id: group.id,
                   event_type: :virtual,
                   virtual_link: "https://meet.example.com/lunch",
                   starts_at: starts_at,
                   ends_at: DateTime.add(starts_at, 1, :hour)
                 },
                 actor: owner,
                 private_arguments: %{series_template_id: template.id}
               )
               |> Ash.create()

      assert [] = Huddl |> Ash.Query.filter(group_id == ^group.id) |> Ash.read!(authorize?: false)
    end

    test "neither a series nor one of its huddlz moves to another group" do
      %{owner: owner, first: first, template: template} = weekly_series()
      %{group: elsewhere} = owned_group()

      assert {:error, %Ash.Error.Invalid{}} =
               template
               |> Ash.Changeset.for_update(:update, %{group_id: elsewhere.id})
               |> Ash.update(authorize?: false)

      assert {:error, %Ash.Error.Invalid{}} =
               Communities.update_huddl(first, %{group_id: elsewhere.id}, actor: owner)

      assert Ash.get!(HuddlTemplate, template.id, authorize?: false).group_id == template.group_id
      assert Ash.get!(Huddl, first.id, authorize?: false).group_id == first.group_id
    end

    test "a private group's series is read by its members and by nobody else" do
      %{owner: owner, group: group, template: template} = weekly_series(is_public: false)
      member = generate(user())
      generate(group_member(group_id: group.id, user_id: member.id, actor: owner))
      %{owner: outsider} = owned_group()

      assert {:ok, %HuddlTemplate{}} = Ash.get(HuddlTemplate, template.id, actor: owner)
      assert {:ok, %HuddlTemplate{}} = Ash.get(HuddlTemplate, template.id, actor: member)
      assert {:error, _not_found} = Ash.get(HuddlTemplate, template.id, actor: outsider)
      assert {:error, _not_found} = Ash.get(HuddlTemplate, template.id, actor: nil)
    end

    test "a series goes when its group is deleted" do
      %{owner: owner, group: group, template: template} = weekly_series()

      assert :ok = Communities.destroy_group(group, actor: owner)
      assert {:error, _not_found} = Ash.get(HuddlTemplate, template.id, authorize?: false)
    end
  end

  # No action links a huddl to a series of another group. A row written
  # before that was so, or outside the application, still names a series only
  # its own group has.
  describe "a huddl whose row names another group's series" do
    test "has no series, whoever reads it" do
      %{first: first, template: template} = weekly_series(is_public: true)
      %{owner: owner, huddl: huddl} = huddl_naming(template)

      assert Ash.load!(huddl, :huddl_template, actor: owner).huddl_template == nil
      assert Ash.load!(huddl, :huddl_template, authorize?: false).huddl_template == nil

      # Read together with a huddl that is in the series, only that one has it.
      [in_series, not_in_series] =
        Ash.load!([first, huddl], :huddl_template, authorize?: false)

      assert in_series.huddl_template.id == template.id
      assert not_in_series.huddl_template == nil

      # Nor does the series count it among its huddlz.
      series = Ash.load!(template, :huddlz, authorize?: false)
      refute huddl.id in Enum.map(series.huddlz, & &1.id)
    end

    test "does not let its organizer read a private group's series" do
      %{template: template} = weekly_series(is_public: false)
      %{owner: owner} = huddl_naming(template)

      assert {:error, _not_found} = Ash.get(HuddlTemplate, template.id, actor: owner)
    end

    test "is announced as the one huddl it is, without the series' schedule" do
      # The series meets at 7:15 in the morning; the huddl below is at 6 PM.
      %{template: template} = weekly_series(start_time: ~T[07:15:00])

      %{owner: owner, group: group, huddl: draft} =
        huddl_naming(template, draft: true, start_time: ~T[18:00:00])

      generate(social_connection(group_id: group.id, moments: [:when_published], actor: owner))
      test = self()

      Req.Test.stub(Huddlz.Social, fn conn ->
        send(test, {:social_post, conn.body_params["text"]})
        Req.Test.json(conn, %{"ok" => true})
      end)

      Communities.publish_huddl!(draft, actor: owner)
      deliver_social_posts()

      assert_receive {:social_post, text}
      assert text =~ draft.title
      assert text =~ "at 6:00 PM"
      refute text =~ "Every"
      refute text =~ "7:15"
      refute_receive {:social_post, _another}

      assert [:when_published] = announcements_of(draft)

      # A second such huddl in the group is announced too; it is not taken
      # for a later date of a series already announced.
      %{huddl: second} =
        huddl_naming(template,
          in: %{owner: owner, group: group},
          title: "Friday retro",
          draft: true
        )

      Communities.publish_huddl!(second, actor: owner)
      deliver_social_posts()

      assert_receive {:social_post, text}
      assert text =~ "Friday retro"
      assert [:when_published] = announcements_of(second)
    end

    test "is not in a series, and is no later date of one" do
      %{first: first, template: template} = weekly_series()
      %{owner: owner, group: group, huddl: huddl} = huddl_naming(template)

      %{huddl: later} =
        huddl_naming(template,
          in: %{owner: owner, group: group},
          date: Date.add(eastern_today(), 5)
        )

      assert Ash.load!(first, :in_series, authorize?: false).in_series
      refute Ash.load!(huddl, :in_series, authorize?: false).in_series
      refute Ash.load!(later, :in_series, actor: owner).in_series

      assert RecurrenceHelper.future_instances(huddl) == []
      assert length(RecurrenceHelper.future_instances(first)) == 2
    end

    test "takes its own group's time zone when it moves online" do
      %{template: template} = weekly_series(time_zone: "America/Los_Angeles")

      %{owner: owner, huddl: huddl} =
        huddl_naming(template, time_zone: "America/New_York", event_type: :in_person)

      updated =
        Communities.update_huddl!(
          huddl,
          %{event_type: :virtual, virtual_link: "https://meet.example.com/online"},
          actor: owner
        )

      assert updated.time_zone == "America/New_York"
    end

    test "is edited on its own when its whole series is edited" do
      %{owner: series_owner, first: first, template: template} = weekly_series()
      %{owner: owner, group: group, huddl: huddl} = huddl_naming(template)
      series_before = series_snapshot(first)

      assert {:ok, updated} =
               Communities.update_huddl(
                 huddl,
                 %{
                   title: "Lunchtime check-in, renamed",
                   edit_type: "all",
                   frequency: "monthly",
                   repeat_until: Date.add(eastern_today(), 60)
                 },
                 actor: owner
               )

      assert updated.title == "Lunchtime check-in, renamed"
      assert huddlz_of(group) == [huddl.id]

      assert HuddlTemplate
             |> Ash.get!(template.id, authorize?: false)
             |> Map.take(@schedule) == Map.take(template, @schedule)

      assert series_snapshot(first) == series_before

      # The series' own group still edits it whole, and that leaves the other
      # group's huddl alone.
      [second | _] = RecurrenceHelper.future_instances(first)
      Communities.rsvp_huddl!(second, actor: generate(user()))

      assert {:ok, _first} =
               Communities.update_huddl(
                 first,
                 %{
                   title: "Thursday pairing, renamed",
                   edit_type: "all",
                   frequency: "weekly",
                   repeat_until: DateTime.to_date(template.repeat_until)
                 },
                 actor: series_owner
               )

      assert Ash.get!(Huddl, second.id, authorize?: false).title == "Thursday pairing, renamed"
      assert Ash.get!(Huddl, huddl.id, authorize?: false).title == "Lunchtime check-in, renamed"
    end

    test "starts no series when its series is regenerated" do
      %{first: first, template: template} = weekly_series()
      %{group: group, huddl: huddl} = huddl_naming(template)
      series_before = series_snapshot(first)

      assert :ok = RegenerateRecurringSeries.perform(%Oban.Job{args: %{"huddl_id" => huddl.id}})

      assert series_snapshot(first) == series_before
      assert huddlz_of(group) == [huddl.id]
    end

    test "is left out when the series itself is edited or regenerated" do
      %{owner: series_owner, first: first, template: template} = weekly_series()

      %{huddl: huddl} = huddl_naming(template, date: Date.add(eastern_today(), 10))
      going = generate(user())
      Communities.rsvp_huddl!(huddl, actor: going)
      before = Map.take(huddl, [:title, :starts_at, :ends_at, :cancelled_at])

      Communities.update_huddl!(
        first,
        %{
          title: "Thursday pairing, renamed",
          edit_type: "all",
          frequency: "weekly",
          repeat_until: DateTime.to_date(first.starts_at)
        },
        actor: series_owner
      )

      assert :ok = RegenerateRecurringSeries.perform(%Oban.Job{args: %{"huddl_id" => first.id}})

      after_edit = Ash.get!(Huddl, huddl.id, load: [:rsvp_count], authorize?: false)
      assert Map.take(after_edit, [:title, :starts_at, :ends_at, :cancelled_at]) == before
      assert after_edit.rsvp_count == 2
    end

    test "stays, as a one-off, when the series' group is deleted" do
      %{owner: series_owner, group: series_group, template: template} = weekly_series()
      %{huddl: huddl} = huddl_naming(template)

      assert :ok = Communities.destroy_group(series_group, actor: series_owner)

      assert Ash.get!(Huddl, huddl.id, authorize?: false).huddl_template_id == nil
    end
  end

  # While a release rolls out, servers still running the one before it start
  # series the old way. Every reader resolves the same founding group.
  # No read writes anything: each test reads inside a read-only transaction.
  describe "a series started without a group during a rollout" do
    test "is never started that way by this release" do
      %{template: template} = weekly_series()

      assert {:error, %Ash.Error.Invalid{}} =
               HuddlTemplate
               |> Ash.Changeset.for_create(
                 :create,
                 template |> Map.take(@schedule) |> Map.put(:frequency, :weekly)
               )
               |> Ash.create(authorize?: false)
    end

    test "is a series of its first huddl's group for every reader" do
      %{owner: owner, group: group, first: first, template: template} =
        weekly_series(is_public: false)

      member = generate(user())
      generate(group_member(group_id: group.id, user_id: member.id, actor: owner))
      %{owner: outsider} = owned_group()
      started_without_a_group(template)

      read_only(fn ->
        dates = [first | RecurrenceHelper.future_instances(first)]
        assert length(dates) == 3

        for date <- dates, reader <- [[actor: owner], [actor: member], [authorize?: false]] do
          loaded = Ash.load!(date, [:huddl_template, :in_series], reader)
          assert loaded.huddl_template.id == template.id
          assert loaded.in_series
        end

        assert %{home_group_id: home} =
                 Ash.get!(HuddlTemplate, template.id, load: [:home_group_id], actor: member)

        assert home == group.id
        assert {:error, _not_found} = Ash.get(HuddlTemplate, template.id, actor: outsider)
      end)

      assert stored_group(template) == nil
    end

    test "has its dates generated, and is edited whole, by a server of this release" do
      %{owner: owner, group: group} = owned_group()
      today = eastern_today()

      first =
        generate(
          huddl(
            title: "Thursday pairing",
            group_id: group.id,
            actor: owner,
            event_type: :virtual,
            virtual_link: "https://meet.example.com/pairing",
            date: Date.add(today, 7),
            is_recurring: true,
            frequency: "weekly",
            repeat_until: Date.add(today, 21)
          )
        )

      started_without_a_group(%{id: first.huddl_template_id})

      assert %{success: 1} = Oban.drain_queue(queue: :default)
      assert [second, third] = RecurrenceHelper.future_instances(first)
      assert second.group_id == group.id and third.group_id == group.id

      Communities.update_huddl!(
        first,
        %{
          title: "Thursday pairing, renamed",
          edit_type: "all",
          frequency: "weekly",
          repeat_until: Date.add(today, 21)
        },
        actor: owner
      )

      assert Ash.get!(Huddl, third.id, authorize?: false).title == "Thursday pairing, renamed"
    end

    test "is announced as a series" do
      %{owner: owner, group: group} = owned_group()
      generate(social_connection(group_id: group.id, moments: [:when_published], actor: owner))
      today = eastern_today()

      draft =
        generate(
          huddl(
            title: "Thursday pairing",
            group_id: group.id,
            actor: owner,
            event_type: :virtual,
            virtual_link: "https://meet.example.com/pairing",
            date: Date.add(today, 7),
            is_recurring: true,
            frequency: "weekly",
            repeat_until: Date.add(today, 21),
            draft: true
          )
        )

      started_without_a_group(%{id: draft.huddl_template_id})
      test = self()

      Req.Test.stub(Huddlz.Social, fn conn ->
        send(test, {:social_post, conn.body_params["text"]})
        Req.Test.json(conn, %{"ok" => true})
      end)

      Communities.publish_huddl!(draft, actor: owner)
      deliver_social_posts()

      assert [:series] = announcements_of(draft)
      assert_receive {:social_post, text}
      assert text =~ "Thursday pairing"
      assert text =~ ~r/Every \w+ at/
      assert stored_group(%{id: draft.huddl_template_id}) == nil
    end

    test "gives one of its huddlz its time zone when that huddl moves online" do
      # The group keeps Eastern time; the series meets at a place on Pacific time.
      %{owner: owner, group: group} = owned_group(time_zone: "America/New_York")

      location =
        generate(
          group_location(group_id: group.id, time_zone: "America/Los_Angeles", actor: owner)
        )

      today = eastern_today()

      first =
        generate(
          huddl(
            title: "Thursday pairing",
            group_id: group.id,
            actor: owner,
            event_type: :in_person,
            group_location_id: location.id,
            date: Date.add(today, 7),
            is_recurring: true,
            frequency: "weekly",
            repeat_until: Date.add(today, 21)
          )
        )

      assert first.time_zone == "America/Los_Angeles"
      started_without_a_group(%{id: first.huddl_template_id})

      online =
        Communities.update_huddl!(
          first,
          %{event_type: :virtual, virtual_link: "https://meet.example.com/online"},
          actor: owner
        )

      assert online.time_zone == "America/Los_Angeles"
      assert stored_group(%{id: first.huddl_template_id}) == nil
    end

    test "is not taken by a huddl of another group that names it" do
      %{first: first, template: template} = weekly_series()
      %{owner: owner, huddl: huddl} = huddl_naming(template)
      started_without_a_group(template)

      read_only(fn ->
        for reader <- [[actor: owner], [authorize?: false]] do
          loaded = Ash.load!(huddl, [:huddl_template, :in_series], reader)
          assert loaded.huddl_template == nil
          refute loaded.in_series
        end

        assert RecurrenceHelper.future_instances(huddl) == []
        assert Ash.load!(first, :in_series, authorize?: false).in_series
      end)
    end

    test "losing the starting huddl cannot give its series to another group" do
      %{first: first, template: template} = weekly_series()
      %{owner: owner, huddl: elsewhere} = huddl_naming(template)
      started_without_a_group(template)

      Huddlz.Repo.query!("DELETE FROM oban_jobs")

      # Even without any surviving dates in the original group, another carrier
      # cannot supply a home. Its creation record alone is also insufficient.
      Huddlz.Repo.query!("DELETE FROM huddlz WHERE group_id = $1", [
        Ecto.UUID.dump!(first.group_id)
      ])

      read_only(fn ->
        refute Ash.load!(elsewhere, :in_series, actor: owner).in_series

        assert Ash.load!(template, :home_group_id, authorize?: false).home_group_id ==
                 first.group_id
      end)
    end

    test "without founding evidence every carrier reads as a one-off" do
      %{first: first, template: template, owner: owner} = weekly_series()
      %{huddl: elsewhere} = huddl_naming(template)
      started_without_a_group(template)
      Huddlz.Repo.query!("DELETE FROM oban_jobs")

      Huddlz.Repo.query!(
        "UPDATE huddl_templates SET creation_xid = NULL WHERE id = $1",
        [Ecto.UUID.dump!(template.id)]
      )

      read_only(fn ->
        for huddl <- [first, elsewhere] do
          loaded = Ash.load!(huddl, [:in_series, :huddl_template], authorize?: false)
          refute loaded.in_series
          assert loaded.huddl_template == nil
          assert RecurrenceHelper.future_instances(huddl) == []

          assert :ok =
                   RegenerateRecurringSeries.perform(%Oban.Job{args: %{"huddl_id" => huddl.id}})
        end

        assert {:error, _} = Ash.get(HuddlTemplate, template.id, actor: owner)
      end)

      assert stored_group(template) == nil
    end

    test "is untouched by a read of another group's huddl" do
      %{template: template} = weekly_series()
      started_without_a_group(template)
      %{owner: owner, first: elsewhere} = weekly_series()

      read_only(fn ->
        assert Ash.load!(elsewhere, [:huddl_template, :in_series], actor: owner).in_series
      end)

      assert stored_group(template) == nil
    end
  end

  test "reading a series writes nothing" do
    %{owner: owner, first: first, template: template} = weekly_series()

    read_only(fn ->
      assert Ash.load!(first, :huddl_template, actor: owner).huddl_template.id == template.id
      assert %HuddlTemplate{} = Ash.get!(HuddlTemplate, template.id, actor: owner)

      # The transaction does refuse a write.
      assert_raise Postgrex.Error, ~r/read-only transaction/, fn ->
        started_without_a_group(template)
      end
    end)
  end

  defp owned_group(opts \\ []) do
    owner = generate(user())

    group =
      generate(
        group(
          owner_id: owner.id,
          is_public: Keyword.get(opts, :is_public, true),
          time_zone: Keyword.get(opts, :time_zone, "America/New_York"),
          actor: owner
        )
      )

    %{owner: owner, group: group}
  end

  defp weekly_series(opts \\ []) do
    %{owner: owner, group: group} = owned = owned_group(opts)
    today = eastern_today()

    first =
      generate(
        huddl(
          title: "Thursday pairing",
          group_id: group.id,
          actor: owner,
          event_type: :virtual,
          virtual_link: "https://meet.example.com/pairing",
          is_private: not group.is_public,
          date: Date.add(today, 7),
          start_time: Keyword.get(opts, :start_time, ~T[14:00:00]),
          is_recurring: true,
          frequency: "weekly",
          repeat_until: Date.add(today, 21)
        )
      )

    Oban.drain_queue(queue: :default)
    template = Ash.get!(HuddlTemplate, first.huddl_template_id, authorize?: false)

    Map.merge(owned, %{first: first, template: template})
  end

  # A huddl of another group whose row names `template`.
  defp huddl_naming(template, opts \\ []) do
    %{owner: owner, group: group} = owned = opts[:in] || owned_group(opts)

    place =
      case Keyword.get(opts, :event_type, :virtual) do
        :virtual ->
          [event_type: :virtual, virtual_link: "https://meet.example.com/lunch"]

        :in_person ->
          location =
            generate(
              group_location(
                group_id: group.id,
                time_zone: Keyword.get(opts, :time_zone, "America/New_York"),
                actor: owner
              )
            )

          [event_type: :in_person, group_location_id: location.id]
      end

    huddl =
      generate(
        huddl(
          [
            title: Keyword.get(opts, :title, "Lunchtime check-in"),
            group_id: group.id,
            actor: owner,
            date: Keyword.get(opts, :date, Date.add(eastern_today(), 3)),
            start_time: Keyword.get(opts, :start_time, ~T[12:00:00]),
            draft: Keyword.get(opts, :draft, false)
          ] ++ place
        )
      )
      |> Ash.Seed.update!(%{huddl_template_id: template.id})

    Map.put(owned, :huddl, huddl)
  end

  # Runs `read` in a transaction that refuses every write, then leaves it.
  defp read_only(read) do
    Huddlz.Repo.transaction(fn ->
      Huddlz.Repo.query!("SET LOCAL transaction_read_only = on")
      read.()
      Huddlz.Repo.rollback(:read)
    end)
  end

  defp stored_group(%{id: template_id}) do
    %{rows: [[group_id]]} =
      Huddlz.Repo.query!("SELECT group_id FROM huddl_templates WHERE id = $1", [
        Ecto.UUID.dump!(template_id)
      ])

    group_id
  end

  defp started_without_a_group(%{id: template_id}) do
    Huddlz.Repo.query!("UPDATE huddl_templates SET group_id = NULL WHERE id = $1", [
      Ecto.UUID.dump!(template_id)
    ])
  end

  defp deliver_social_posts do
    AshOban.Test.schedule_and_run_triggers(SocialPost,
      drain_queues?: true,
      with_scheduled: true,
      with_recursion: true
    )
  end

  defp announcements_of(huddl) do
    SocialPost
    |> Ash.Query.filter(huddl_id == ^huddl.id)
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.occasion)
  end

  defp huddlz_of(group) do
    Huddl
    |> Ash.Query.filter(group_id == ^group.id)
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.id)
  end

  # The series as the people going to it see it: each of its huddlz with its
  # title, times and whether it is still on.
  defp series_snapshot(first) do
    [Ash.get!(Huddl, first.id, authorize?: false) | RecurrenceHelper.future_instances(first)]
    |> Enum.sort_by(& &1.starts_at, DateTime)
    |> Enum.map(&Map.take(&1, [:id, :title, :starts_at, :ends_at, :cancelled_at]))
  end
end
