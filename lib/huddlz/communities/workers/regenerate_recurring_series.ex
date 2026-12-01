defmodule Huddlz.Communities.Workers.RegenerateRecurringSeries do
  @moduledoc """
  Generates the future instances of a recurring huddl series off the request
  path. Generation and its completion marker commit together, preserving
  reservations and subsequent organizer edits if the job is replayed.
  """
  use Oban.Worker, queue: :default, max_attempts: 3

  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.Changes.RecipientHelpers
  alias Huddlz.Communities.Huddl.RecurrenceHelper
  alias Huddlz.Communities.HuddlTemplate
  alias Huddlz.Notifications
  alias Huddlz.Repo
  import Ecto.Query, only: [from: 2]
  require Logger

  @impl Oban.Worker
  def timeout(_job), do: :timer.minutes(25)

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"huddl_id" => huddl_id}} = job) do
    result = Repo.transact(fn -> generate_once(job, huddl_id) end, timeout: :timer.minutes(20))

    case result do
      {:ok, :generated} ->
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

  defp generate_once(%Oban.Job{__meta__: %{state: :loaded}, id: id}, huddl_id) do
    job = Repo.one!(from j in Oban.Job, where: j.id == ^id, lock: "FOR UPDATE")

    if job.meta["series_generated"] do
      {:ok, :generated}
    else
      with :ok <- generate(huddl_id) do
        Repo.update!(
          Ecto.Changeset.change(job, meta: Map.put(job.meta, "series_generated", true))
        )

        {:ok, :generated}
      end
    end
  end

  defp generate_once(_job, huddl_id) do
    with :ok <- generate(huddl_id), do: {:ok, :generated}
  end

  defp generate(huddl_id) do
    huddl =
      Huddl
      |> Ash.Query.for_read(:get_for_recurrence, %{id: huddl_id})
      |> Ash.Query.lock(:for_update)
      |> Ash.Query.load(:huddl_template)
      |> Ash.read_one!(authorize?: false)

    case huddl do
      # Cancelled before its series was generated: there is no series to start.
      %Huddl{cancelled_at: %DateTime{}} ->
        :ok

      %Huddl{huddl_template: %HuddlTemplate{} = template} ->
        RecurrenceHelper.regenerate_series(huddl, template)

      _ ->
        # The huddl was deleted before the job ran, or it isn't part of a
        # series — nothing to generate.
        :ok
    end
  end

  @doc "Queue the organizer's failure notice once for this generation job."
  def notify_failure(%Oban.Job{args: %{"huddl_id" => huddl_id}} = job) do
    case Repo.transact(fn -> enqueue_failure_once(job, huddl_id) end) do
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
        with {:ok, _} <- enqueue_failure(huddl_id) do
          Repo.update(
            Ecto.Changeset.change(locked, meta: Map.put(locked.meta, "failure_notified", true))
          )
        end
    end
  end

  defp enqueue_failure_once(_job, huddl_id), do: enqueue_failure(huddl_id)

  defp enqueue_failure(huddl_id) do
    with {:ok, %Huddl{} = huddl} <- get_huddl_for_failure_notification(huddl_id) do
      Notifications.deliver(
        failure_recipient(huddl),
        :recurring_huddl_generation_failed,
        failure_payload(huddl)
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

  defp failure_payload(huddl) do
    %{
      "huddl_id" => huddl.id,
      "series_id" => huddl.huddl_template_id,
      "huddl_title" => huddl.title,
      "group_name" => huddl.group.name,
      "group_slug" => huddl.group.slug
    }
  end
end
