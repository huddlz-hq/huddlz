defmodule Huddlz.SeeThrough do
  @moduledoc """
  Does work that has to be finished even when whoever asked for it is gone: a page
  that's been closed, or a server that's being replaced, which waits for it.

  The wait has to fit in `kill_timeout` in `fly.toml`, next to everything else a
  stopping server waits for.
  """

  # A check is over in half of it, which leaves the rest for saving what came of it.
  @longest :timer.seconds(60)

  @doc "How long a stopping server waits, in milliseconds. The work has to be quicker."
  @spec longest() :: pos_integer()
  def longest, do: @longest

  @doc "Does `work` and returns what comes of it."
  @spec run((-> result), Supervisor.supervisor()) :: result when result: var
  def run(work, supervisor \\ Huddlz.TaskSupervisor) do
    supervisor
    |> Task.Supervisor.async_nolink(
      fn ->
        # Or it would be stopped at once, without the wait.
        Process.flag(:trap_exit, true)
        work.()
      end,
      shutdown: @longest
    )
    |> Task.await(:infinity)
  end
end
