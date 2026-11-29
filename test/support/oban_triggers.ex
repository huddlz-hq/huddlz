defmodule Huddlz.ObanTriggers do
  @moduledoc """
  Runs an AshOban trigger the way production does: the generated scheduler
  finds the due records, then the generated worker loads each one and runs
  the action, with no actor and with authorization on.

  Calling the action directly with `authorize?: false` skips how the worker
  loads the record, which is where field policies apply. A trigger whose
  action only works on a fully readable record passes that kind of test and
  fails every run in production.

  Only the trigger's own jobs run. Anything they enqueue, such as
  notification deliveries, stays queued for the test to drain when it means to.
  """

  import Ecto.Query

  alias Huddlz.Repo

  @doc "Schedule and perform one trigger. Returns each worker's result."
  def run!(resource, trigger_name) do
    trigger = AshOban.Info.oban_trigger(resource, trigger_name)
    AshOban.schedule(resource, trigger)

    perform_queued(trigger.scheduler)
    perform_queued(trigger.worker)
  end

  defp perform_queued(module) do
    worker = inspect(module)

    from(job in Oban.Job, where: job.worker == ^worker and job.state == "available")
    |> Repo.all()
    |> Enum.map(fn job ->
      result = module.perform(job)
      Repo.delete!(job)
      result
    end)
  end
end
