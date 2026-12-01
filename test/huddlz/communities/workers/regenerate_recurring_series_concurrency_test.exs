defmodule Huddlz.Communities.Workers.RegenerateRecurringSeriesConcurrencyTest do
  use ExUnit.Case, async: false

  import Huddlz.Generator
  import Ecto.Query, only: [from: 2]

  alias Ecto.Adapters.SQL.Sandbox
  alias Huddlz.{Audit, Repo}
  alias Huddlz.Communities.Huddl.RecurrenceHelper
  alias Huddlz.Communities.Workers.RegenerateRecurringSeries

  test "two overlapping runs create each date once" do
    Sandbox.unboxed_run(Repo, fn ->
      owner = generate(user())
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
            repeat_until: Date.add(today, 15)
          )
        )

      on_exit(fn -> Sandbox.unboxed_run(Repo, fn -> cleanup(owner, group, source) end) end)
      before = deadlocks()
      job = %Oban.Job{args: %{"huddl_id" => source.id}, attempt: 1, max_attempts: 3}
      parent = self()

      {:ok, contender} =
        Repo.transact(fn ->
          # The second worker reads the series before either new date is visible.
          assert :ok = RegenerateRecurringSeries.perform(job)

          task =
            Task.async(fn ->
              Sandbox.unboxed_run(Repo, fn ->
                %{rows: [[pid]]} = Repo.query!("SELECT pg_backend_pid()")
                send(parent, {:running, pid})
                RegenerateRecurringSeries.perform(job)
              end)
            end)

          assert_receive {:running, pid}, 5_000
          wait_for_block(pid, System.monotonic_time(:millisecond) + 5_000)
          {:ok, task}
        end)

      assert :ok = Task.await(contender, 10_000)
      assert deadlocks() == before

      assert source
             |> RecurrenceHelper.future_instances()
             |> Enum.map(&DateTime.to_date(&1.starts_at))
             |> Enum.sort(Date) ==
               [Date.add(today, 8), Date.add(today, 15)]
    end)
  end

  defp wait_for_block(pid, deadline) do
    %{rows: [[blocked]]} =
      Repo.query!("SELECT pg_backend_pid() = ANY(pg_blocking_pids($1))", [pid])

    unless blocked do
      assert System.monotonic_time(:millisecond) < deadline,
             "the second worker never waited for the first"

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

  defp cleanup(owner, group, source) do
    Repo.query!("DELETE FROM oban_jobs WHERE args->>'huddl_id' = $1 OR args->>'user_id' = $2", [
      source.id,
      owner.id
    ])

    for resource <- Audit.version_resources() do
      Repo.delete_all(from v in resource, where: v.actor_id == ^owner.id)
    end

    Repo.query!("DELETE FROM groups WHERE id = $1", [Ecto.UUID.dump!(group.id)])
    Repo.query!("DELETE FROM users WHERE id = $1", [Ecto.UUID.dump!(owner.id)])
  end
end
