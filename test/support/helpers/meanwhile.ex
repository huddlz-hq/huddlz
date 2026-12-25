defmodule Huddlz.Test.Meanwhile do
  @moduledoc "Makes something happen at an exact point in the middle of a request or a job."

  @doc """
  Runs `fun` once, when this test's process has just read `table` for the
  `nth` time from now.

  Whatever the code under test decides after that read, it decides in a world
  where `fun` has already happened.
  """
  @spec right_after_reading(String.t(), pos_integer(), (-> any())) :: :ok
  def right_after_reading(table, nth \\ 1, fun) do
    id = {__MODULE__, make_ref()}

    config = %{
      id: id,
      table: table,
      reads: :counters.new(1, []),
      nth: nth,
      fun: fun,
      test: self()
    }

    ExUnit.Callbacks.on_exit(fn -> :telemetry.detach(id) end)
    :telemetry.attach(id, [:huddlz, :repo, :query], &__MODULE__.act/4, config)
  end

  @doc false
  def act(_event, _measurements, %{source: table, query: "SELECT" <> _}, %{table: table} = config) do
    if self() == config.test do
      :counters.add(config.reads, 1, 1)
      if :counters.get(config.reads, 1) == config.nth, do: happen(config)
    end
  end

  def act(_event, _measurements, _metadata, _config), do: :ok

  defp happen(config) do
    :telemetry.detach(config.id)
    config.fun.()
    send(config.test, {:happened_after_reading, config.table})
  end
end
