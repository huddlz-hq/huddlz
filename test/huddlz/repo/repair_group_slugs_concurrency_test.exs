defmodule Huddlz.Repo.RepairGroupSlugsConcurrencyTest do
  @moduledoc """
  The repair beside other writers, each on its own connection: it never
  overwrites an owner's edit, never holds up another group, and never waits
  for a slug while holding a group someone else is waiting for.
  """
  use ExUnit.Case, async: false

  import Ecto.Query
  import Huddlz.Generator

  alias Ecto.Adapters.SQL.Sandbox
  alias Huddlz.{Audit, Repo}
  alias Huddlz.Communities.Group.SlugRepair

  test "an owner who has locked their group to edit it keeps their edit" do
    Sandbox.unboxed_run(Repo, fn ->
      owner = generate(user(role: :user))
      cleanup_on_exit([owner])
      group = generate(group(actor: owner))
      other = generate(group(actor: owner))
      id = Ecto.UUID.dump!(group.id)

      Repo.query!("UPDATE groups SET slug = 'Old Slug' WHERE id = $1", [id])

      # The edit as the app makes it: a locking read first, the write after.
      edit =
        paused(fn ->
          Repo.query!("SELECT id FROM groups WHERE id = $1 FOR NO KEY UPDATE", [id])
          fn -> Repo.query!("UPDATE groups SET slug = 'owners-choice' WHERE id = $1", [id]) end
        end)

      # The repair waits for the table behind the owner, holding nothing, and
      # gives up rather than keep other writers waiting.
      repair = on_its_own_connection(fn -> SlugRepair.run(Repo) end)
      wait_until_blocked_by(repair, edit)
      assert {:error, :busy} = Task.await(repair.task, 5_000)

      assert %{num_rows: 1} =
               Repo.query!("UPDATE groups SET description = 'still writable' WHERE id = $1", [
                 Ecto.UUID.dump!(other.id)
               ])

      resume(edit)
      repair_when_writers_finish()

      assert %{rows: [["owners-choice"]]} =
               Repo.query!("SELECT slug FROM groups WHERE id = $1", [id])
    end)
  end

  test "it changes nothing while a group is still being created with the slug it wants" do
    Sandbox.unboxed_run(Repo, fn ->
      owner = generate(user(role: :user))
      cleanup_on_exit([owner])
      legacy = generate(group(actor: owner))
      legacy_id = Ecto.UUID.dump!(legacy.id)
      owner_id = Ecto.UUID.dump!(owner.id)
      wanted = "wanted-#{System.unique_integer([:positive])}"
      broken = String.upcase(wanted)

      Repo.query!("UPDATE groups SET slug = $2 WHERE id = $1", [legacy_id, broken])

      # An account deletion holds the owner's row, and will archive their groups.
      deletion =
        paused(fn ->
          Repo.query!("SELECT id FROM users WHERE id = $1 FOR UPDATE", [owner_id])

          fn ->
            Repo.query!("UPDATE groups SET archived_at = now() WHERE id = $1", [legacy_id])
          end
        end)

      # A new group claims the slug the repair wants, and waits for the owner's row.
      creation = on_its_own_connection(fn -> generate(group(actor: owner, slug: wanted)) end)
      wait_until_blocked_by(creation, deletion)

      # The repair cannot have the table while that group is half made. It
      # holds no row of its own, so the deletion is not kept from the legacy
      # group, and it leaves without changing anything.
      assert {:error, :busy} = SlugRepair.run(Repo)

      assert %{rows: [[^broken]]} =
               Repo.query!("SELECT slug FROM groups WHERE id = $1", [legacy_id])

      resume(deletion)
      assert %{slug: ^wanted} = Task.await(creation.task, 10_000)

      # Now the slug is truly taken, and the repair takes the next one.
      repair_when_writers_finish()

      assert %{rows: [[repaired]]} =
               Repo.query!("SELECT slug FROM groups WHERE id = $1", [legacy_id])

      assert repaired == wanted <> "-" <> String.slice(legacy.id, 0, 8)
    end)
  end

  test "persistent contention exhausts the repair job and records why" do
    Sandbox.unboxed_run(Repo, fn ->
      before = deadlocks()
      owner = generate(user())
      cleanup_on_exit([owner])
      group = generate(group(actor: owner))
      id = Ecto.UUID.dump!(group.id)
      Repo.query!("UPDATE groups SET slug = 'Busy Legacy' WHERE id = $1", [id])

      job = SlugRepair.new(%{}, queue: :repair_test) |> Oban.insert!()
      drain = fn -> Oban.drain_queue(queue: :repair_test, with_scheduled: true) end

      writer =
        paused(fn ->
          Repo.query!("SELECT id FROM groups WHERE id = $1 FOR UPDATE", [id])
          fn -> :ok end
        end)

      try do
        earliest = DateTime.add(DateTime.utc_now(), 60)
        first = on_its_own_connection(drain)
        wait_until_blocked_by(first, writer)
        assert %{snoozed: 1} = Task.await(first.task)
        scheduled = Repo.get!(Oban.Job, job.id).scheduled_at
        assert DateTime.compare(scheduled, earliest) in [:eq, :gt]
        assert DateTime.compare(scheduled, DateTime.add(DateTime.utc_now(), 60)) in [:lt, :eq]

        for _ <- 2..4, do: assert(%{snoozed: 1} = drain.())
        for _ <- 1..(job.max_attempts - 1), do: assert(%{failure: 1} = drain.())
        assert %{discard: 1} = drain.()

        failed = Repo.get!(Oban.Job, job.id)
        assert failed.state == "discarded"
        assert length(failed.errors) == job.max_attempts
        assert Enum.all?(failed.errors, &(&1["error"] =~ "groups table stayed busy"))
        assert deadlocks() == before
      after
        resume(writer)
        Repo.delete!(job)
      end
    end)
  end

  test "an account deletion, a new group and the repair at once never end in a deadlock" do
    Sandbox.unboxed_run(Repo, fn ->
      before = deadlocks()

      for round <- 1..6 do
        owner =
          generate(user(role: :user, hashed_password: Bcrypt.hash_pwd_salt("Password123!")))

        cleanup_on_exit([owner])
        legacy = generate(group(actor: owner))
        wanted = "contested-#{round}-#{System.unique_integer([:positive])}"

        Repo.query!("UPDATE groups SET slug = $2 WHERE id = $1", [
          Ecto.UUID.dump!(legacy.id),
          String.upcase(wanted)
        ])

        together([
          fn -> Huddlz.Accounts.delete_account(owner, "Password123!", actor: owner) end,
          fn -> create_group(owner, wanted) end,
          fn -> SlugRepair.run(Repo) end
        ])
      end

      # The database counts every deadlock it had to break, whoever lost.
      Process.sleep(1_500)
      assert deadlocks() == before
    end)
  end

  # Both contention assertions above exercise the repair's own 500 ms budget.
  # For the subsequent uncontended pass, wait for any remaining writers and
  # keep the table until the repair completes on this same connection.
  defp repair_when_writers_finish do
    assert {:ok, :ok} =
             Repo.transaction(fn ->
               Repo.query!("LOCK TABLE groups IN EXCLUSIVE MODE", [], timeout: 5_000)
               SlugRepair.run(Repo)
             end)
  end

  defp create_group(owner, slug) do
    Huddlz.Communities.Group
    |> Ash.Changeset.for_create(
      :create_group,
      %{
        name: "Contested #{slug}",
        description: "Made while the repair and a deletion run",
        location: "Tucson",
        latitude: 32.2226,
        longitude: -110.9747,
        time_zone: "America/Phoenix",
        is_public: true,
        slug: slug
      },
      actor: owner
    )
    |> Ash.create()
  end

  defp together(funs) do
    parent = self()

    tasks = Enum.map(funs, &start_waiting(parent, &1))

    for %{pid: pid} <- tasks, do: assert_receive({:ready, ^pid}, 5_000)
    Enum.each(tasks, &send(&1.pid, :go))
    Task.await_many(tasks, 20_000)
  end

  defp start_waiting(parent, fun) do
    Task.async(fn -> Sandbox.unboxed_run(Repo, fn -> when_told(parent, fun) end) end)
  end

  defp when_told(parent, fun) do
    send(parent, {:ready, self()})

    receive do
      :go -> fun.()
    after
      5_000 -> flunk("Start signal was not received")
    end
  end

  defp deadlocks do
    Repo.query!("SELECT pg_stat_clear_snapshot()")

    %{rows: [[count]]} =
      Repo.query!("SELECT deadlocks FROM pg_stat_database WHERE datname = current_database()")

    count
  end

  # Runs `first` inside a transaction on its own connection and holds the
  # transaction open; `first` returns what to run when resumed.
  defp paused(first) do
    parent = self()

    task = Task.async(fn -> Sandbox.unboxed_run(Repo, fn -> hold(parent, first) end) end)

    task_pid = task.pid
    assert_receive {:paused, ^task_pid, backend}, 5_000
    %{task: task, backend: backend}
  end

  defp hold(parent, first) do
    Repo.transaction(fn ->
      %{rows: [[pid]]} = Repo.query!("SELECT pg_backend_pid()")
      rest = first.()
      send(parent, {:paused, self(), pid})

      receive do
        :resume -> rest.()
      after
        10_000 -> flunk("Resume signal was not received")
      end
    end)
  end

  defp resume(%{task: task}) do
    send(task.pid, :resume)
    assert {:ok, _} = Task.await(task, 10_000)
  end

  defp on_its_own_connection(fun) do
    parent = self()

    task =
      Task.async(fn ->
        Sandbox.unboxed_run(Repo, fn ->
          %{rows: [[pid]]} = Repo.query!("SELECT pg_backend_pid()")
          send(parent, {:started, self(), pid})
          fun.()
        end)
      end)

    task_pid = task.pid
    assert_receive {:started, ^task_pid, backend}, 5_000
    %{task: task, backend: backend}
  end

  # The database itself says who is waiting for whom.
  defp wait_until_blocked_by(waiter, blocker, attempts \\ 100)

  defp wait_until_blocked_by(_waiter, _blocker, 0), do: flunk("The wait never began")

  defp wait_until_blocked_by(waiter, blocker, attempts) do
    %{rows: [[blockers]]} = Repo.query!("SELECT pg_blocking_pids($1)", [waiter.backend])

    if blocker.backend in blockers do
      :ok
    else
      Process.sleep(50)
      wait_until_blocked_by(waiter, blocker, attempts - 1)
    end
  end

  defp cleanup_on_exit(users) do
    ids = Enum.map(users, & &1.id)
    on_exit(fn -> Sandbox.unboxed_run(Repo, fn -> delete_fixtures(ids) end) end)
  end

  defp delete_fixtures(ids) do
    for resource <- Audit.version_resources() do
      Repo.delete_all(from version in resource, where: version.actor_id in ^ids)
    end

    Repo.query!(
      "DELETE FROM oban_jobs WHERE args->>'user_id' = ANY($1) OR args->'user_ids' ?| $1",
      [ids]
    )

    uuids = Enum.map(ids, &Ecto.UUID.dump!/1)
    Repo.query!("DELETE FROM groups WHERE owner_id = ANY($1::uuid[])", [uuids])
    Repo.query!("DELETE FROM users WHERE id = ANY($1::uuid[])", [uuids])
  end
end
