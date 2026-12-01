defmodule Huddlz.Communities.Workers.ReportDiscardedSeries do
  @moduledoc """
  Reports unfinished generation jobs that Oban discarded while their worker
  was down. Read durable job state so a restart during reporting is retried.
  """
  use Oban.Worker, queue: :default

  import Ecto.Query

  alias Huddlz.Communities.Workers.RegenerateRecurringSeries
  alias Huddlz.Repo
  alias Oban.Job

  @impl Oban.Worker
  def perform(_job) do
    worker = Oban.Worker.to_string(RegenerateRecurringSeries)

    from(j in Job,
      where: j.worker == ^worker and j.state == "discarded",
      where: is_nil(j.meta["series_generated"]) and is_nil(j.meta["failure_notified"]),
      order_by: j.id,
      limit: 100
    )
    |> Repo.all()
    |> Enum.each(&RegenerateRecurringSeries.notify_failure/1)
  end
end
