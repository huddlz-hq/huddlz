defmodule Huddlz.Test.Helpers.Overlap do
  @moduledoc "Has two things happen at the same moment, on two real database connections."

  import ExUnit.Assertions

  alias Ecto.Adapters.SQL.Sandbox
  alias Huddlz.Repo

  @doc """
  Runs `first`, starts `second` on another connection, and commits `first` only once
  `second` is waiting for it. Returns what `second` does. Call it in
  `Ecto.Adapters.SQL.Sandbox.unboxed_run/2`.
  """
  def overlap(first, second) do
    {:ok, waiter} =
      Repo.transact(fn ->
        first.()
        waiter = start_waiter(self(), second)
        assert_receive {:backend, pid}, 5_000
        await_lock_wait(pid, System.monotonic_time(:millisecond) + 5_000)
        {:ok, waiter}
      end)

    Task.await(waiter, 10_000)
  end

  defp start_waiter(parent, action) do
    Task.async(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        %{rows: [[pid]]} = Repo.query!("SELECT pg_backend_pid()")
        send(parent, {:backend, pid})
        action.()
      end)
    end)
  end

  defp await_lock_wait(pid, deadline) do
    %{rows: [[waiting]]} =
      Repo.query!("SELECT pg_backend_pid() = ANY(pg_blocking_pids($1))", [pid])

    unless waiting do
      assert System.monotonic_time(:millisecond) < deadline,
             "the expected PostgreSQL lock wait did not begin"

      await_lock_wait(pid, deadline)
    end
  end
end
