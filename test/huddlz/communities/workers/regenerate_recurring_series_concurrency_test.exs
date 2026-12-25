defmodule Huddlz.Communities.Workers.RegenerateRecurringSeriesConcurrencyTest do
  use ExUnit.Case, async: false

  import Huddlz.Generator
  import Ecto.Query, only: [from: 2]

  alias Ecto.Adapters.SQL.Sandbox
  alias Huddlz.{Audit, Repo}
  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.RecurrenceHelper
  alias Huddlz.Communities.HuddlCoverImage
  alias Huddlz.Communities.Workers.RegenerateRecurringSeries
  alias Huddlz.Storage.HuddlCoverImages

  setup do
    Sandbox.unboxed_run(Repo, fn ->
      owner = generate(user())
      guest = generate(user())
      group = generate(group(owner_id: owner.id, actor: owner))
      today = eastern_today()

      source =
        generate(
          huddl(
            group_id: group.id,
            creator_id: owner.id,
            actor: owner,
            date: Date.add(today, 1),
            frequency: "weekly",
            is_recurring: true,
            repeat_until: Date.add(today, 22)
          )
        )

      on_exit(fn ->
        Sandbox.unboxed_run(Repo, fn -> cleanup([owner.id, guest.id], group, source) end)
      end)

      %{owner: owner, guest: guest, source: source, today: today}
    end)
  end

  test "generation waiting on an edit all only supplies dates on the committed schedule", ctx do
    %{owner: owner, source: source, today: today} = ctx

    Sandbox.unboxed_run(Repo, fn ->
      before = deadlocks()

      {:ok, contender} =
        Repo.transact(fn ->
          Communities.update_huddl!(
            source,
            %{
              edit_type: "all",
              starts_at: DateTime.add(source.starts_at, 1, :hour),
              ends_at: DateTime.add(source.ends_at, 1, :hour),
              frequency: :weekly,
              repeat_until: Date.add(today, 22)
            },
            actor: owner
          )

          {:ok, start_blocked_worker(source)}
        end)

      assert :ok = Task.await(contender, 10_000)
      assert :ok = run_worker(source)
      assert deadlocks() == before

      actual =
        Repo.all(
          from h in Huddl,
            where: h.huddl_template_id == ^source.huddl_template_id,
            order_by: h.starts_at,
            select: h.starts_at
        )

      expected =
        for days <- [1, 8, 15, 22] do
          DateTime.new!(Date.add(today, days), ~T[15:00:00], source.time_zone)
          |> DateTime.shift_zone!("Etc/UTC")
        end

      assert actual == expected
    end)
  end

  test "two overlapping runs create each date once", %{source: source, today: today} do
    Sandbox.unboxed_run(Repo, fn ->
      before = deadlocks()

      {:ok, contender} =
        Repo.transact(fn ->
          # The second worker reads the series before either new date is visible.
          assert :ok = run_worker(source)
          {:ok, start_blocked_worker(source)}
        end)

      assert :ok = Task.await(contender, 10_000)
      assert deadlocks() == before

      assert source
             |> RecurrenceHelper.future_instances()
             |> Enum.map(&DateTime.to_date(&1.starts_at))
             |> Enum.sort(Date) ==
               [Date.add(today, 8), Date.add(today, 15), Date.add(today, 22)]
    end)
  end

  test "a guest can RSVP to another huddl while the series cover is copying", ctx do
    %{owner: owner, guest: guest, source: source} = ctx

    Sandbox.unboxed_run(Repo, fn ->
      other = generate(huddl(group_id: source.group_id, creator_id: owner.id, actor: owner))

      HuddlCoverImage
      |> Ash.Changeset.for_create(:create, %{
        huddl_id: source.id,
        storage_path: "/uploads/#{source.id}.jpg",
        thumbnail_path: "/uploads/#{source.id}_thumb.jpg",
        filename: "series.jpg",
        size_bytes: 100,
        content_type: "image/jpeg"
      })
      |> Ash.create!(authorize?: false)

      parent = self()

      Mox.expect(Huddlz.MockStorage, :copy, fn _, path, _ ->
        send(parent, {:copy_started, path})
        assert_receive :finish_copy, 10_000
        {:ok, path}
      end)

      Mox.stub(Huddlz.MockStorage, :copy, fn _, path, _ -> {:ok, path} end)

      Mox.stub(Huddlz.MockStorage, :delete, fn path ->
        send(parent, {:discarded, path})
        :ok
      end)

      job = Repo.one!(from j in Oban.Job, where: j.args["huddl_id"] == ^source.id)
      contender = RegenerateRecurringSeries.new(%{"huddl_id" => source.id}) |> Oban.insert!()

      {worker, worker_pid} = start_on_connection(fn -> RegenerateRecurringSeries.perform(job) end)
      assert_receive {:copy_started, staged_path}, 5_000

      {rsvp, rsvp_pid} =
        start_on_connection(fn -> Communities.rsvp_huddl!(other, actor: guest) end)

      try do
        await_unblocked_rsvp(
          rsvp,
          rsvp_pid,
          worker_pid,
          System.monotonic_time(:millisecond) + 5_000
        )

        # A second worker can finish the series before the first copy returns.
        assert :ok = RegenerateRecurringSeries.perform(contender)
      after
        send(worker.pid, :finish_copy)
        assert :ok = Task.await(worker, 10_000)
      end

      thumbnail = HuddlCoverImages.generate_thumbnail_path(staged_path)
      assert_receive {:discarded, ^staged_path}
      assert_receive {:discarded, ^thumbnail}

      for date <- RecurrenceHelper.future_instances(source) do
        cover = Communities.get_current_huddl_cover_image!(date.id, authorize?: false)
        refute cover.storage_path == staged_path
        refute cover.thumbnail_path == thumbnail
      end

      assert [_spot] = Communities.check_user_rsvp!(other.id, actor: guest)
    end)
  end

  defp await_unblocked_rsvp(task, rsvp_pid, worker_pid, deadline) do
    %{rows: [[blockers]]} = Repo.query!("SELECT pg_blocking_pids($1)", [rsvp_pid])

    refute worker_pid in blockers,
           "the RSVP is waiting on the worker's group lock during storage I/O"

    case Task.yield(task, 10) do
      {:ok, %Huddl{}} ->
        :ok

      nil ->
        assert System.monotonic_time(:millisecond) < deadline,
               "the RSVP did not finish during the copy"

        await_unblocked_rsvp(task, rsvp_pid, worker_pid, deadline)
    end
  end

  defp run_worker(source) do
    RegenerateRecurringSeries.perform(%Oban.Job{
      args: %{"huddl_id" => source.id},
      attempt: 1,
      max_attempts: 3
    })
  end

  defp start_blocked_worker(source) do
    {task, pid} = start_on_connection(fn -> run_worker(source) end)
    wait_for_block(pid, System.monotonic_time(:millisecond) + 5_000)
    task
  end

  defp start_on_connection(fun) do
    parent = self()

    task =
      Task.async(fn ->
        Sandbox.unboxed_run(Repo, fn ->
          %{rows: [[pid]]} = Repo.query!("SELECT pg_backend_pid()")
          send(parent, {:running, pid})
          fun.()
        end)
      end)

    assert_receive {:running, pid}, 5_000
    {task, pid}
  end

  defp wait_for_block(pid, deadline) do
    %{rows: [[blocked]]} =
      Repo.query!("SELECT pg_backend_pid() = ANY(pg_blocking_pids($1))", [pid])

    unless blocked do
      assert System.monotonic_time(:millisecond) < deadline,
             "generation never waited for the open transaction"

      Process.sleep(10)
      wait_for_block(pid, deadline)
    end
  end

  defp deadlocks do
    Repo.query!("SELECT pg_stat_clear_snapshot()")

    %{rows: [[count]]} =
      Repo.query!("SELECT deadlocks FROM pg_stat_database WHERE datname = current_database()")

    count
  end

  defp cleanup(user_ids, group, source) do
    Repo.query!(
      "DELETE FROM oban_jobs WHERE args->>'huddl_id' = $1 OR args->>'user_id' = ANY($2) OR args->'user_ids' ?| $2",
      [source.id, user_ids]
    )

    for resource <- Audit.version_resources() do
      Repo.delete_all(from v in resource, where: v.actor_id in ^user_ids)
    end

    Repo.query!("DELETE FROM groups WHERE id = $1", [Ecto.UUID.dump!(group.id)])

    Repo.query!("DELETE FROM users WHERE id = ANY($1::uuid[])", [
      Enum.map(user_ids, &Ecto.UUID.dump!/1)
    ])
  end
end
