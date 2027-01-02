defmodule RecurringHuddlGenerationSteps do
  use Cucumber.StepDefinition

  import Ecto.Query
  import ExUnit.Assertions
  import Huddlz.Generator
  import Huddlz.Test.Helpers.Authentication, only: [login: 2]

  alias Ecto.Migration.Runner
  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.HuddlCoverImage
  alias Huddlz.Communities.Workers.RegenerateRecurringSeries
  alias Huddlz.Notifications
  alias Huddlz.Repo
  alias Huddlz.Repo.Migrations.BaselineSeriesFailureNotices
  alias Huddlz.Storage

  step "a weekly recurring virtual huddl with a cover image", context do
    context
    |> create_recurring_huddl(
      event_type: :virtual,
      virtual_link: "https://meet.example.com/weekly",
      is_private: true,
      max_attendees: 24
    )
    |> attach_cover_image()
  end

  step "a weekly recurring hybrid huddl", context do
    create_recurring_huddl(context,
      event_type: :hybrid,
      virtual_link: "https://meet.example.com/hybrid"
    )
  end

  step "a weekly recurring huddl with a capacity of {int}",
       %{args: [capacity]} = context do
    create_recurring_huddl(context, max_attendees: capacity)
  end

  step "an organizer created a weekly series in a private group", context do
    owner = generate(user())
    organizer = generate(user())

    {group, [membership]} =
      generate_group_with_members(
        owner: owner,
        group: [is_public: false],
        members: [%{user: organizer, role: :organizer}]
      )

    huddl =
      generate(
        huddl(
          group_id: group.id,
          actor: organizer,
          date: Date.add(eastern_today(), 1),
          is_recurring: true,
          frequency: "weekly",
          repeat_until: Date.add(eastern_today(), 15)
        )
      )

    Map.merge(context, %{owner: owner, organizer: organizer, membership: membership, huddl: huddl})
  end

  step "the series creator left the group", context do
    :ok = Communities.leave_group!(context.membership, actor: context.organizer)
    context
  end

  step "the group owner RSVPs to both dates", context do
    for occurrence <- future_occurrences(context.huddl) do
      Communities.rsvp_huddl!(occurrence, actor: context.owner)
    end

    context
  end

  step "the former organizer is absent from both guest lists", context do
    for occurrence <- future_occurrences(context.huddl) do
      guests = Communities.list_huddl_attendees!(occurrence.id, actor: context.owner)
      assert Enum.any?(guests, &(&1.user_id == context.owner.id))
      refute Enum.any?(guests, &(&1.user_id == context.organizer.id))
    end

    context
  end

  step "a weekly recurring huddl", context do
    create_recurring_huddl(context)
  end

  step "a weekly recurring virtual huddl that cannot generate future occurrences", context do
    context =
      create_recurring_huddl(context,
        event_type: :virtual,
        virtual_link: "https://meet.example.com/failure"
      )

    Repo.update_all(
      from(h in "huddlz", where: h.id == type(^context.huddl.id, Ecto.UUID)),
      set: [virtual_link: nil]
    )

    context
  end

  step "its recurring occurrences are generated", context do
    assert :ok = perform_job(context.huddl)
    context
  end

  step "its recurring occurrences are generated in the background", context do
    Oban.drain_queue(queue: :default)
    context
  end

  step "its recurring occurrences are generated twice", context do
    assert :ok = perform_job(context.huddl)
    assert :ok = perform_job(context.huddl)
    context
  end

  step "its final recurring generation attempt runs", context do
    run_final_attempt(context.huddl)
    context
  end

  step "the organizer was notified of its final failure before restart recovery was deployed",
       context do
    generation = generation_job(context.huddl)
    run_final_attempt(context.huddl)

    # The previous worker queued the notice without writing job metadata.
    Repo.update_all(generation, set: [meta: %{}])

    version = 20_261_201_230_000

    unless Code.ensure_loaded?(BaselineSeriesFailureNotices) do
      Code.require_file("priv/repo/migrations/#{version}_baseline_series_failure_notices.exs")
    end

    Runner.run(
      Repo,
      Repo.config(),
      version,
      BaselineSeriesFailureNotices,
      :forward,
      :up,
      :up,
      log: false
    )

    context
  end

  step "a restart interrupts its final generation attempt", context do
    generation = generation_job(context.huddl)
    job = Repo.one!(generation)

    Repo.update_all(generation,
      set: [
        state: "executing",
        attempt: job.max_attempts,
        attempted_at: DateTime.add(DateTime.utc_now(), -2, :hour)
      ]
    )

    assert {:ok, [%{state: "discarded"}]} =
             Oban.Engine.rescue_jobs(Oban.config(), Oban.Job, rescue_after: :timer.hours(1))

    context
  end

  step "discarded generation jobs are checked twice", context do
    cron = Application.fetch_env!(:huddlz, Oban)[:plugins][Oban.Plugins.Cron][:crontab]
    reporter = Huddlz.Communities.Workers.ReportDiscardedSeries
    assert Enum.any?(cron, &match?({_schedule, ^reporter}, &1))

    for _tick <- 1..2 do
      reporter.new(%{}) |> Oban.insert!()
      assert %{success: 1} = Oban.drain_queue(queue: :default)
    end

    context
  end

  step "the organizer cancels it before its occurrences are generated", context do
    Map.put(context, :huddl, Communities.cancel_huddl!(context.huddl, nil, actor: context.owner))
  end

  step "no future occurrences should exist", context do
    assert future_occurrences(context.huddl) == []
    context
  end

  step "two future occurrences should exist", context do
    assert length(future_occurrences(context.huddl)) == 2
    context
  end

  step "every occurrence should retain the virtual huddl details and cover image", context do
    for occurrence <- future_occurrences(context.huddl) do
      assert occurrence.virtual_link == "https://meet.example.com/weekly"
      assert occurrence.max_attendees == 24
      assert occurrence.is_private
      assert occurrence.creator_id == context.owner.id
      assert occurrence.group_id == context.group.id

      assert {:ok, image} =
               Communities.get_current_huddl_cover_image(occurrence.id, authorize?: false)

      assert image.filename == "recurrence.jpg"
      assert Storage.exists?(image.storage_path)
      assert Storage.exists?(image.thumbnail_path)
    end

    context
  end

  step "the organizer sees the cover image on every date", context do
    for occurrence <- future_occurrences(context.huddl) do
      %{display_image_url: url} = Ash.load!(occurrence, :display_image_url, actor: context.owner)

      cover =
        context.conn
        |> login(context.owner)
        |> Phoenix.ConnTest.dispatch(HuddlzWeb.Endpoint, :get, url, nil)
        |> Phoenix.ConnTest.response(200)

      assert cover == File.read!("test/fixtures/test_image.jpg")
    end

    context
  end

  step "every occurrence should retain both hybrid locations", context do
    for occurrence <- future_occurrences(context.huddl) do
      assert occurrence.physical_location == "123 Main St, Anytown, USA"
      assert occurrence.virtual_link == "https://meet.example.com/hybrid"
    end

    context
  end

  step "every occurrence should have a capacity of {int}",
       %{args: [capacity]} = context do
    assert Enum.all?(future_occurrences(context.huddl), &(&1.max_attendees == capacity))
    context
  end

  step "the organizer should receive a recurring generation failure notification", context do
    assert {:ok, %{results: notifications}} =
             Notifications.list_for_user(actor: context.owner, page: [limit: 10])

    assert 1 ==
             Enum.count(
               notifications,
               &(&1.trigger == "recurring_huddl_generation_failed")
             )

    assert 1 ==
             Repo.aggregate(
               from(j in Oban.Job,
                 where: j.args["trigger"] == "recurring_huddl_generation_failed",
                 where: j.args["user_id"] == ^context.owner.id
               ),
               :count
             )

    context
  end

  step "the organizer should receive no recurring generation failure notification", context do
    assert {:ok, %{results: notices}} =
             Notifications.list_for_user(actor: context.owner, page: [limit: 10])

    refute Enum.any?(notices, &(&1.trigger == "recurring_huddl_generation_failed"))
    context
  end

  step "a monthly huddl on January 31 in {int}", %{args: [year]} = context do
    create_recurring_huddl(context,
      date: Date.new!(year, 1, 31),
      start_time: ~T[18:30:00],
      frequency: "monthly",
      repeat_until: Date.new!(year, 5, 1)
    )
  end

  step "its next monthly dates should be {string}", %{args: [dates]} = context do
    actual =
      context.huddl
      |> future_occurrences()
      |> Enum.map(fn occurrence ->
        occurrence.starts_at
        |> DateTime.shift_zone!(occurrence.time_zone)
        |> DateTime.to_date()
        |> Date.to_iso8601()
      end)
      |> Enum.sort()

    assert actual == String.split(dates, ", ")
    context
  end

  step "an attendee RSVPs to the March occurrence", context do
    march = monthly_occurrence(context.huddl, 3)
    attendee = generate(user())
    Communities.rsvp_huddl!(march, actor: attendee)
    Map.merge(context, %{march: march, attendee: attendee})
  end

  step "the organizer renames the whole series from the February occurrence", context do
    Communities.update_huddl!(
      monthly_occurrence(context.huddl, 2),
      %{
        title: "Renamed monthly series",
        edit_type: "all",
        frequency: "monthly",
        repeat_until: Date.new!(context.huddl.starts_at.year, 5, 1)
      },
      actor: context.owner
    )

    context
  end

  step "the attendee should retain their RSVP to the same March occurrence", context do
    march = monthly_occurrence(context.huddl, 3)
    assert march.id == context.march.id
    attendees = Communities.list_huddl_attendees!(march.id, actor: context.attendee)
    assert Enum.any?(attendees, &(&1.user_id == context.attendee.id))
    context
  end

  defp monthly_occurrence(huddl, month) do
    huddl
    |> future_occurrences()
    |> Enum.find(&(DateTime.shift_zone!(&1.starts_at, &1.time_zone).month == month))
  end

  defp create_recurring_huddl(context, opts \\ []) do
    owner = generate(user(role: :user))
    group = generate(group(is_public: true, owner_id: owner.id, actor: owner))

    huddl =
      generate(
        huddl(
          Keyword.merge(
            [
              title: "Recurring",
              group_id: group.id,
              creator_id: owner.id,
              actor: owner,
              group_location_id: address_book_location_id(group.id),
              date: Date.add(eastern_today(), 1),
              is_recurring: true,
              frequency: "weekly",
              repeat_until: Date.add(eastern_today(), 15)
            ],
            opts
          )
        )
      )

    Map.merge(context, %{owner: owner, group: group, huddl: huddl})
  end

  defp attach_cover_image(context) do
    source_file = "test/fixtures/test_image.jpg"
    storage_path = "/uploads/huddl_cover_images/#{context.huddl.id}/recurrence.jpg"
    thumbnail_path = "/uploads/huddl_cover_images/#{context.huddl.id}/recurrence_thumb.jpg"

    assert {:ok, ^storage_path} = Storage.put(source_file, storage_path, "image/jpeg")
    assert {:ok, ^thumbnail_path} = Storage.put(source_file, thumbnail_path, "image/jpeg")

    assert {:ok, _image} =
             HuddlCoverImage
             |> Ash.Changeset.for_create(:create, %{
               filename: "recurrence.jpg",
               content_type: "image/jpeg",
               size_bytes: File.stat!(source_file).size,
               storage_path: storage_path,
               thumbnail_path: thumbnail_path,
               huddl_id: context.huddl.id
             })
             |> Ash.create(authorize?: false)

    context
  end

  defp run_final_attempt(huddl) do
    generation = generation_job(huddl)
    job = Repo.one!(generation)
    Repo.update_all(generation, set: [attempt: job.max_attempts - 1])
    Oban.drain_queue(queue: :default)
    assert Repo.reload!(job).state == "discarded"
  end

  defp generation_job(huddl) do
    worker = Oban.Worker.to_string(RegenerateRecurringSeries)
    from(j in Oban.Job, where: j.worker == ^worker and j.args["huddl_id"] == ^huddl.id)
  end

  defp perform_job(huddl) do
    RegenerateRecurringSeries.perform(%Oban.Job{
      args: %{"huddl_id" => huddl.id},
      attempt: 1,
      max_attempts: 3
    })
  end

  defp future_occurrences(huddl) do
    Huddl
    |> Ash.Query.for_read(:siblings_in_series, %{
      huddl_template_id: huddl.huddl_template_id,
      group_id: huddl.group_id,
      starting_after: huddl.starts_at
    })
    |> Ash.read!(authorize?: false)
  end
end
