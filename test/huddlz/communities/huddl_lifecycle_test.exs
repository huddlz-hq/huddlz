defmodule Huddlz.Communities.HuddlLifecycleTest do
  use Huddlz.DataCase, async: true
  use Oban.Testing, repo: Huddlz.Repo

  import Huddlz.Generator

  alias Ecto.Adapters.SQL.Sandbox
  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.HuddlAttendee
  alias Huddlz.Communities.HuddlTemplate
  alias Huddlz.Communities.Workers.RegenerateRecurringSeries
  alias Huddlz.Notifications.Notification

  require Ash.Query

  setup do
    owner = generate(user(role: :user))
    member = generate(user(role: :user))

    {group, _memberships} =
      generate_group_with_members(
        owner: owner,
        group: [is_public: true],
        members: [%{user: member, role: :member}]
      )

    %{owner: owner, member: member, group: group}
  end

  @tag :huddl_lifecycle
  test "a draft is private to organizers and excluded from discovery", context do
    draft = create_draft(context)

    assert Huddl.draft?(draft)
    assert draft.published_at == nil
    assert draft.published_by_id == nil
    assert {:error, _error} = Communities.get_huddl(draft.id, actor: context.member)
    assert {:error, _error} = Communities.get_huddl(draft.id)

    assert Communities.get_huddl!(draft.id, actor: context.owner).id == draft.id

    assert [] =
             Communities.search_huddlz!(
               nil,
               :all,
               nil,
               nil,
               nil,
               nil,
               nil,
               actor: context.owner,
               page: false
             )
  end

  @tag :huddl_lifecycle
  test "publishing is explicit, authorized, and idempotent", context do
    draft = create_draft(context)

    assert notification_count(context.member.id, "huddl_new") == 0

    assert {:error, %Ash.Error.Forbidden{}} =
             Communities.publish_huddl(draft, actor: context.member)

    assert {:ok, published} = Communities.publish_huddl(draft, actor: context.owner)
    assert Huddl.published?(published)
    assert %DateTime{} = published.published_at
    assert published.published_by_id == context.owner.id

    assert {:ok, _same_state} = Communities.publish_huddl(published, actor: context.owner)
    assert notification_count(context.member.id, "huddl_new") == 1
  end

  @tag :huddl_lifecycle
  test "cancelling preserves the huddl and RSVP history and is idempotent", context do
    huddl = generate(huddl(group_id: context.group.id, creator_id: context.owner.id))

    Communities.rsvp_huddl!(huddl, actor: context.member)

    assert {:ok, cancelled} =
             Communities.cancel_huddl(huddl, "Venue lost power", actor: context.owner)

    assert Huddl.cancelled?(cancelled)
    assert cancelled.cancellation_reason == "Venue lost power"
    assert %DateTime{} = cancelled.cancelled_at
    assert cancelled.cancelled_by_id == context.owner.id
    assert Communities.get_huddl!(cancelled.id, actor: context.member).id == cancelled.id

    assert 2 ==
             HuddlAttendee
             |> Ash.Query.filter(huddl_id == ^huddl.id)
             |> Ash.count!(authorize?: false)

    assert {:ok, _same_state} =
             Communities.cancel_huddl(cancelled, "A duplicate submission", actor: context.owner)

    assert notification_count(context.member.id, "huddl_cancelled") == 1
  end

  @tag :huddl_lifecycle
  test "a stale edit records a schedule the huddl has returned to", %{group: group, owner: owner} do
    original = generate(huddl(group_id: group.id, actor: owner))

    denver =
      generate(group_location(group_id: group.id, actor: owner, time_zone: "America/Denver"))

    opts = [actor: owner]

    in_denver = Communities.update_huddl!(original, %{group_location_id: denver.id}, opts)
    Communities.update_huddl!(in_denver, %{group_location_id: original.group_location_id}, opts)

    Communities.update_huddl!(
      in_denver,
      %{
        starts_at: DateTime.add(in_denver.starts_at, 1, :day),
        ends_at: DateTime.add(in_denver.ends_at, 1, :day)
      },
      opts
    )

    current = Communities.get_huddl!(original.id)
    assert current.previous_starts_at == original.starts_at
    assert current.previous_time_zone == original.time_zone
  end

  @tag :huddl_lifecycle
  test "a draft whose end time has passed cannot be published", context do
    draft =
      Ash.Seed.update!(create_draft(context), %{
        starts_at: DateTime.add(DateTime.utc_now(), -2, :hour),
        ends_at: DateTime.add(DateTime.utc_now(), -1, :hour)
      })

    assert {:error, %Ash.Error.Invalid{} = error} =
             Communities.publish_huddl(draft, actor: context.owner)

    assert Exception.message(error) =~ "already ended"
    assert Huddl.draft?(Communities.get_huddl!(draft.id, actor: context.owner))
    assert notification_count(context.member.id, :huddl_new) == 0
  end

  @tag :huddl_lifecycle
  test "invalid lifecycle transitions return handled errors", context do
    draft = create_draft(context)

    assert {:error, %Ash.Error.Invalid{}} =
             Communities.cancel_huddl(draft, nil, actor: context.owner)

    published = generate(huddl(group_id: context.group.id, creator_id: context.owner.id))
    cancelled = Communities.cancel_huddl!(published, nil, actor: context.owner)

    assert {:error, %Ash.Error.Invalid{}} =
             Communities.publish_huddl(cancelled, actor: context.owner)
  end

  @tag :huddl_lifecycle
  test "an ended huddl cannot be cancelled while completion is pending", context do
    now = DateTime.utc_now()

    ended =
      Ash.Seed.seed!(Huddl, %{
        time_zone: "America/New_York",
        title: "Already Ended",
        description: "Waiting for scheduled completion",
        starts_at: DateTime.add(now, -2, :hour),
        ends_at: DateTime.add(now, -1, :hour),
        event_type: :virtual,
        virtual_link: "https://example.com/ended",
        is_private: false,
        group_id: context.group.id,
        creator_id: context.owner.id,
        published_at: DateTime.add(now, -3, :hour),
        published_by_id: context.owner.id
      })

    assert {:error, %Ash.Error.Invalid{}} =
             Communities.cancel_huddl(ended, nil, actor: context.owner)
  end

  @tag :requires_huddl_template
  test "publishing a recurring draft leaves sibling drafts unpublished", context do
    template =
      HuddlTemplate
      |> Ash.Changeset.for_create(:create, %{
        group_id: context.group.id,
        frequency: :weekly,
        repeat_until: Date.add(Date.utc_today(), 30),
        starts_at_local: NaiveDateTime.new!(Date.add(Date.utc_today(), 2), ~T[14:00:00]),
        ends_at_local: NaiveDateTime.new!(Date.add(Date.utc_today(), 2), ~T[15:00:00]),
        time_zone: "America/New_York"
      })
      |> Ash.create!(authorize?: false)

    source =
      generate(
        huddl(
          group_id: context.group.id,
          creator_id: context.owner.id,
          huddl_template_id: template.id,
          draft: true,
          date: Date.add(Date.utc_today(), 2)
        )
      )

    future =
      generate(
        huddl(
          group_id: context.group.id,
          creator_id: context.owner.id,
          huddl_template_id: template.id,
          draft: true,
          date: Date.add(Date.utc_today(), 9)
        )
      )

    assert {:ok, _published} = Communities.publish_huddl(source, actor: context.owner)

    assert Huddl.draft?(Communities.get_huddl!(future.id, actor: context.owner))

    assert notification_count(context.member.id, "huddl_new") == 1
  end

  @tag :requires_huddl_template
  test "only an organizer can publish a whole series, and every date says who did", context do
    draft = create_draft_series(context)
    Oban.drain_queue(queue: :default)

    assert {:error, %Ash.Error.Forbidden{}} =
             Communities.publish_huddl(draft, %{whole_series: true}, actor: context.member)

    Communities.publish_huddl!(draft, %{whole_series: true}, actor: context.owner)

    dates = Ash.read!(Huddl, actor: context.member)
    assert length(dates) == 3
    assert Enum.all?(dates, &(&1.published_by_id == context.owner.id))
    assert notification_count(context.member.id, "huddl_new") == 1
  end

  @tag :requires_huddl_template
  test "a whole series is announced by the date that is first by then", context do
    opened_first = create_draft_series(context)
    Oban.drain_queue(queue: :default)

    Communities.update_huddl!(
      opened_first,
      %{date: Date.add(Date.utc_today(), 30), start_time: ~T[18:00:00], duration_minutes: 60},
      actor: context.owner
    )

    Communities.publish_huddl!(opened_first, %{whole_series: true}, actor: context.owner)

    [now_first, _second, moved] =
      Huddl |> Ash.read!(actor: context.member) |> Enum.sort_by(& &1.starts_at, DateTime)

    assert moved.id == opened_first.id

    assert [%{payload: %{"huddl_id" => announced}}] =
             Notification
             |> Ash.Query.filter(user_id == ^context.member.id and trigger == "huddl_new")
             |> Ash.read!(authorize?: false)

    assert announced == now_first.id
  end

  @tag :requires_huddl_template
  test "a series that lost its first draft is still not published until its dates are added",
       context do
    first = create_draft_series(context)
    [job] = all_enqueued(worker: RegenerateRecurringSeries)

    # Dates exist, and the job that adds them has not finished.
    assert :ok = RegenerateRecurringSeries.perform(job)
    Communities.destroy_huddl!(first, actor: context.owner)
    [second | _] = Ash.read!(Huddl, actor: context.owner)

    assert {:error, %Ash.Error.Invalid{errors: [%{message: "The dates of this series" <> _}]}} =
             Communities.publish_huddl(second, %{whole_series: true}, actor: context.owner)

    Oban.drain_queue(queue: :default)
    Communities.publish_huddl!(second, %{whole_series: true}, actor: context.owner)
    assert Huddl |> Ash.read!(actor: context.member) |> length() == 2
  end

  @tag :requires_huddl_template
  test "a job queued by an earlier release, which named no series, holds it back too", context do
    first = create_draft_series(context)
    [job] = all_enqueued(worker: RegenerateRecurringSeries)
    Repo.update!(Ecto.Changeset.change(job, args: %{"huddl_id" => first.id}))

    assert :ok = RegenerateRecurringSeries.perform(job)
    Communities.destroy_huddl!(first, actor: context.owner)
    [second | _] = Ash.read!(Huddl, actor: context.owner)

    assert {:error, %Ash.Error.Invalid{errors: [%{message: "The dates of this series" <> _}]}} =
             Communities.publish_huddl(second, %{whole_series: true}, actor: context.owner)
  end

  @tag :huddl_lifecycle
  test "published and cancelled huddlz cannot be hard-deleted", context do
    published = generate(huddl(group_id: context.group.id, creator_id: context.owner.id))

    assert {:error, %Ash.Error.Forbidden{}} =
             Communities.destroy_huddl(published, actor: context.owner)

    cancelled = Communities.cancel_huddl!(published, nil, actor: context.owner)

    assert {:error, %Ash.Error.Forbidden{}} =
             Communities.destroy_huddl(cancelled, actor: context.owner)

    draft = create_draft(context)
    assert :ok = Communities.destroy_huddl(draft, actor: context.owner)
  end

  @tag :huddl_lifecycle
  test "a published huddl is over once its end time passes, with nothing stored", context do
    now = DateTime.utc_now()

    ended =
      Ash.Seed.seed!(Huddl, %{
        time_zone: "America/New_York",
        title: "Already Ended",
        description: "Over by the clock",
        starts_at: DateTime.add(now, -2, :hour),
        ends_at: DateTime.add(now, -1, :hour),
        event_type: :virtual,
        virtual_link: "https://example.com/ended",
        is_private: false,
        group_id: context.group.id,
        creator_id: context.owner.id,
        published_at: DateTime.add(now, -3, :hour),
        published_by_id: context.owner.id
      })

    ended = Communities.get_huddl!(ended.id, actor: context.owner, load: [:status])

    assert ended.status == :completed
    assert Huddl.published?(ended)

    assert {:ok, past} =
             Communities.get_past_group_huddlz(context.group.id, actor: context.owner)

    assert ended.id in Enum.map(past, & &1.id)

    assert {:error, %Ash.Error.Invalid{}} =
             Communities.cancel_huddl(ended, nil, actor: context.owner)
  end

  @tag :huddl_lifecycle
  test "concurrent publication attempts transition and notify once", context do
    draft = create_draft(context)
    test_process = self()

    tasks =
      Enum.map(1..2, fn _attempt ->
        Task.async(fn ->
          send(test_process, {:publish_ready, self()})

          receive do
            :publish -> Communities.publish_huddl(draft, actor: context.owner)
          end
        end)
      end)

    Enum.each(tasks, fn task ->
      Sandbox.allow(Huddlz.Repo, test_process, task.pid)
      task_pid = task.pid
      assert_receive {:publish_ready, ^task_pid}
    end)

    Enum.each(tasks, &send(&1.pid, :publish))

    assert tasks
           |> Task.await_many()
           |> Enum.all?(&match?({:ok, %{published_at: %DateTime{}}}, &1))

    assert notification_count(context.member.id, "huddl_new") == 1
  end

  defp create_draft(context) do
    generate(
      huddl(
        group_id: context.group.id,
        creator_id: context.owner.id,
        draft: true
      )
    )
  end

  defp create_draft_series(context) do
    generate(
      huddl(
        group_id: context.group.id,
        creator_id: context.owner.id,
        actor: context.owner,
        draft: true,
        date: Date.add(Date.utc_today(), 2),
        is_recurring: true,
        frequency: "weekly",
        repeat_until: Date.add(Date.utc_today(), 17)
      )
    )
  end

  defp notification_count(user_id, trigger) do
    Notification
    |> Ash.Query.filter(user_id == ^user_id and trigger == ^trigger)
    |> Ash.count!(authorize?: false)
  end
end
