defmodule Huddlz.JobRecovery do
  @moduledoc """
  Caps execution in the Oban executor, including AshOban's generated
  schedulers, which have no configurable timeout callback. Workers may set a
  shorter timeout through Oban. The ceiling is below Lifeline's rescue age.
  """

  @ceiling :timer.minutes(30)
  @events for phase <- [:start, :stop, :exception], do: [:oban, :job, phase]

  def attach do
    case :telemetry.attach_many(__MODULE__, @events, &__MODULE__.handle/4, @ceiling) do
      :ok -> :ok
      {:error, :already_exists} -> :ok
    end
  end

  # A missing acknowledgement can come from a node running the previous
  # release. Its outbound jobs did not record provider handoffs.
  def interrupted?(%Oban.Job{attempt: attempt, errors: errors})
      when is_integer(attempt) and attempt > 1,
      do: not Enum.any?(errors, &(&1["attempt"] == attempt - 1))

  def interrupted?(_job), do: false

  def detach, do: :telemetry.detach(__MODULE__)

  def handle(
        [:oban, :job, :start],
        _,
        %{conf: %{name: Oban}, job: %Oban.Job{__meta__: %{state: :loaded}} = job},
        ceiling
      ) do
    # Oban runs each production job in its own task. A drain may reuse the
    # calling process, so cancel the timer as soon as that attempt ends.
    reason = Oban.TimeoutError.exception({job.worker, ceiling})
    {:ok, timer} = :timer.exit_after(ceiling, reason)
    Process.put({__MODULE__, job.id}, timer)
  end

  def handle([:oban, :job, phase], _, %{conf: %{name: Oban}, job: job}, _)
      when phase in [:stop, :exception] do
    if timer = Process.delete({__MODULE__, job.id}), do: :timer.cancel(timer)
  end

  def handle(_name, _measurements, _metadata, _ceiling), do: :ok
end
