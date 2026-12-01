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

      repair = on_its_own_connection(fn -> SlugRepair.run(Repo) end)
      wait_until_blocked_by(repair, edit)

      # The repair is waiting for the owner's row and holds up nobody else.
      assert %{num_rows: 1} =
               Repo.query!("UPDATE groups SET description = 'still writable' WHERE id = $1", [
                 Ecto.UUID.dump!(other.id)
               ])

      resume(edit)
      assert :ok = Task.await(repair.task, 10_000)

      assert %{rows: [["owners-choice"]]} =
               Repo.query!("SELECT slug FROM groups WHERE id = $1", [id])
    end)
  end

  test "it lets go of a group instead of waiting for a slug someone is still claiming" do
    Sandbox.unboxed_run(Repo, fn ->
      owner = generate(user(role: :user))
      cleanup_on_exit([owner])
      legacy = generate(group(actor: owner))
      legacy_id = Ecto.UUID.dump!(legacy.id)
      owner_id = Ecto.UUID.dump!(owner.id)
      wanted = "wanted-#{System.unique_integer([:positive])}"

      Repo.query!("UPDATE groups SET slug = $2 WHERE id = $1", [legacy_id, String.upcase(wanted)])

      # An account deletion holds the owner's row, and will archive their groups.
      deletion =
        paused(fn ->
          Repo.query!("SELECT id FROM users WHERE id = $1 FOR UPDATE", [owner_id])

          fn ->
            Repo.query!("UPDATE groups SET archived_at = now() WHERE id = $1", [legacy_id])
          end
        end)

      # A new group claims the slug the repair wants, and waits for the owner's row.
      creation =
        on_its_own_connection(fn ->
          generate(group(actor: owner, slug: wanted))
        end)

      wait_until_blocked_by(creation, deletion)

      # The repair meets the unfinished claim, lets the group go and moves on.
      assert :ok = SlugRepair.run(Repo)

      assert %{rows: [[repaired]]} =
               Repo.query!("SELECT slug FROM groups WHERE id = $1", [legacy_id])

      assert repaired == wanted <> "-" <> String.slice(legacy.id, 0, 8)

      # Nothing is left waiting on the repair: the deletion goes through, then the creation.
      resume(deletion)
      assert %{slug: ^wanted} = Task.await(creation.task, 10_000)
    end)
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

    Repo.query!("DELETE FROM oban_jobs WHERE args->>'user_id' = ANY($1)", [ids])
    uuids = Enum.map(ids, &Ecto.UUID.dump!/1)
    Repo.query!("DELETE FROM groups WHERE owner_id = ANY($1::uuid[])", [uuids])
    Repo.query!("DELETE FROM users WHERE id = ANY($1::uuid[])", [uuids])
  end
end
