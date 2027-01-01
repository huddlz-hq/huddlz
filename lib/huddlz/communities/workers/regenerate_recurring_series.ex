defmodule Huddlz.Communities.Workers.RegenerateRecurringSeries do
  @moduledoc """
  Generates the future instances of a recurring huddl series off the request
  path. Enqueued when a recurring huddl is created. A retry fills the
  remaining dates and preserves completed dates and their guests.
  """
  use Oban.Worker, queue: :default, max_attempts: 3

  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.Changes.RecipientHelpers
  alias Huddlz.Communities.Huddl.RecurrenceHelper
  alias Huddlz.Communities.HuddlTemplate
  alias Huddlz.Notifications
  alias Huddlz.Notifications.{Notification, Payload}
  alias Huddlz.Repo
  import Ecto.Query, only: [from: 2]
  require Ash.Query
  require Logger

  @impl Oban.Worker
  def timeout(_job), do: :timer.minutes(25)

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"huddl_id" => huddl_id}} = job) do
    case generate_occurrences(current_series(huddl_id), job.id) do
      :ok ->
        :ok

      {:error, reason} ->
        notify_failure(job)
        {:cancel, reason}
    end
  rescue
    exception ->
      if job.attempt >= job.max_attempts, do: notify_failure(job)
      reraise exception, __STACKTRACE__
  end

  @doc "Whether dates are still being added to the series with this template."
  def pending?(huddl_template_id) do
    # A job queued by an earlier release doesn't name its series, so it may be
    # for this one. To be dropped once none of those are left.
    Repo.exists?(
      from j in Oban.Job,
        where: j.worker == ^Oban.Worker.to_string(__MODULE__),
        where: j.state not in ["completed", "cancelled", "discarded"],
        where:
          j.args["huddl_template_id"] == ^huddl_template_id or
            is_nil(j.args["huddl_template_id"])
    )
  end

  defp current_series(huddl_id) do
    Huddl
    |> Ash.Query.for_read(:get_for_recurrence, %{id: huddl_id})
    |> Ash.Query.filter(is_nil(cancelled_at) and in_series)
    |> Ash.Query.load(:huddl_template)
    |> Ash.read_one!(authorize?: false)
  end

  defp generate_occurrences(%Huddl{huddl_template: %HuddlTemplate{} = template} = huddl, job_id),
    do: RecurrenceHelper.regenerate_series(huddl, template, job_id)

  defp generate_occurrences(_no_current_series, _job_id), do: :ok

  @doc "Queue the organizer's failure notice once for this generation job."
  def notify_failure(%Oban.Job{args: %{"huddl_id" => huddl_id}} = job) do
    case Ash.transact(Notification, fn -> enqueue_failure_once(job, huddl_id) end) do
      {:ok, _} -> :ok
      {:error, reason} -> log_notification_failure(huddl_id, reason)
    end
  rescue
    exception -> log_notification_failure(huddl_id, Exception.message(exception))
  end

  defp enqueue_failure_once(%Oban.Job{__meta__: %{state: :loaded}} = job, huddl_id) do
    # An operator may already have retried the discarded job, or another
    # reporter may have notified the organizer since the scan.
    pending =
      from j in Oban.Job,
        where: j.id == ^job.id and j.state == ^job.state,
        where: is_nil(j.meta["failure_notified"]) and is_nil(j.meta["series_generated"]),
        lock: "FOR UPDATE"

    case Repo.one(pending) do
      nil ->
        {:ok, :already_handled}

      locked ->
        record_outcome(locked, huddl_id)
    end
  end

  defp enqueue_failure_once(_job, huddl_id), do: enqueue_failure(huddl_id)

  defp record_outcome(job, huddl_id) do
    if job.state == "discarded" and generation_complete?(current_series(huddl_id)) do
      mark(job, "series_generated")
    else
      with {:ok, _} <- enqueue_failure(huddl_id), do: mark(job, "failure_notified")
    end
  end

  defp generation_complete?(%Huddl{huddl_template: %HuddlTemplate{} = template}),
    do: RecurrenceHelper.generation_complete?(template)

  defp generation_complete?(_no_current_series), do: true

  defp mark(job, key) do
    Repo.update(Ecto.Changeset.change(job, meta: Map.put(job.meta, key, true)))
  end

  defp enqueue_failure(huddl_id) do
    with {:ok, %Huddl{} = huddl} <- get_huddl_for_failure_notification(huddl_id) do
      Notifications.deliver(
        failure_recipient(huddl),
        :recurring_huddl_generation_failed,
        Map.put(Payload.huddl(huddl), "series_id", huddl.huddl_template_id)
      )
    end
  end

  defp log_notification_failure(huddl_id, reason) do
    Logger.error(
      "Failed to notify organizer about recurring huddl generation failure for " <>
        "#{huddl_id}: #{inspect(reason)}"
    )
  end

  defp get_huddl_for_failure_notification(huddl_id) do
    Huddl
    |> Ash.Query.for_read(:get_for_recurrence, %{id: huddl_id})
    |> Ash.Query.load([:creator, group: :owner])
    |> Ash.read_one(authorize?: false)
  end

  # Whoever scheduled the series hears about it while they can still fix it.
  # Once they no longer own or organize the group, the owner does instead.
  defp failure_recipient(%Huddl{creator: creator, group: group}) do
    if creator && creator.id in RecipientHelpers.group_organizer_user_ids(group.id) do
      creator
    else
      group.owner
    end
  end
end
