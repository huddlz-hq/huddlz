defmodule Huddlz.Notifications.PushFanOutWorker do
  @moduledoc """
  Oban worker that finds the phones a notification goes to, and queues a
  `Huddlz.Notifications.PushWorker` job for each.

  A notification is often raised inside the transaction of what it is about,
  where a failed query undoes everything. Looking the phones up here means
  trouble with them can be retried, and never costs anyone the inbox row, the
  email, or the change itself.
  """

  use Oban.Worker,
    queue: :push,
    max_attempts: 5,
    unique: [period: 60]

  alias Huddlz.Notifications
  alias Huddlz.Notifications.PushDevice
  alias Huddlz.Notifications.PushWorker
  alias Huddlz.Notifications.Triggers
  alias Huddlz.Repo

  require Ash.Query

  @doc "Queue a notification for every phone of every person in `deliveries`, a list of `{user_id, payload}`."
  @spec enqueue([{Ecto.UUID.t(), map()}], Triggers.t()) :: :ok | {:error, term()}
  def enqueue(deliveries, trigger) do
    if Triggers.push(trigger) != :never and Notifications.push_configured?(),
      do: insert_each(deliveries, trigger),
      else: :ok
  end

  # People told the same thing share a job.
  defp insert_each(deliveries, trigger) do
    deliveries
    |> Enum.group_by(fn {_user_id, payload} -> payload end, fn {user_id, _payload} -> user_id end)
    |> Enum.reduce_while(:ok, fn {payload, user_ids}, :ok ->
      %{
        user_ids: Enum.sort(user_ids),
        trigger: Triggers.preference_key(trigger),
        payload: payload
      }
      |> new()
      |> Oban.insert()
      |> case do
        {:ok, _job} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  # All or none, so a retry repeats nothing.
  @impl true
  def perform(%Oban.Job{args: %{"user_ids" => user_ids} = args}) do
    {:ok, :ok} =
      Repo.transaction(fn ->
        for device <- devices(user_ids) do
          args
          |> Map.take(["trigger", "payload"])
          |> Map.merge(%{"device_id" => device.id, "user_id" => device.user_id})
          |> PushWorker.new()
          |> Oban.insert!()
        end

        :ok
      end)

    :ok
  end

  defp devices(user_ids) do
    PushDevice
    |> Ash.Query.filter(user_id in ^user_ids)
    |> Ash.Query.select([:id, :user_id])
    |> Ash.read!(authorize?: false)
  end
end
