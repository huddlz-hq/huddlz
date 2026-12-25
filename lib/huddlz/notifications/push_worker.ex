defmodule Huddlz.Notifications.PushWorker do
  @moduledoc """
  Oban worker that sends one notification to one phone.

  Each phone has its own job, so retrying one never repeats a notification on
  another. Whether the person should still get it is decided when the job
  runs, by `Huddlz.Notifications.push_now/5`, as it is for email.
  """

  use Oban.Worker,
    queue: :push,
    max_attempts: 5,
    unique: [period: 60]

  alias Huddlz.Accounts.User
  alias Huddlz.Notifications
  alias Huddlz.Notifications.PushDevice
  alias Huddlz.Notifications.Triggers

  require Ash.Query
  require Logger

  @doc """
  Queue a notification for every phone of every person in `deliveries`, a
  list of `{user_id, payload}`. People without a phone cost nothing further.
  """
  @spec enqueue([{Ecto.UUID.t(), map()}], atom()) :: :ok | {:error, term()}
  def enqueue([], _trigger), do: :ok

  def enqueue(deliveries, trigger) do
    if Triggers.push(trigger) != :never and Notifications.push_configured?(),
      do: insert_each(Map.new(deliveries), trigger),
      else: :ok
  end

  defp insert_each(payloads, trigger) do
    payloads
    |> Map.keys()
    |> devices()
    |> Enum.reduce_while(:ok, fn device, :ok ->
      case insert(device, trigger, Map.fetch!(payloads, device.user_id)) do
        {:ok, _job} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp insert(device, trigger, payload) do
    %{
      device_id: device.id,
      user_id: device.user_id,
      trigger: Triggers.preference_key(trigger),
      payload: payload
    }
    |> new()
    |> Oban.insert()
  end

  defp devices(user_ids) do
    PushDevice
    |> Ash.Query.filter(user_id in ^user_ids)
    |> Ash.Query.select([:id, :user_id])
    |> Ash.read!(authorize?: false)
  end

  @impl true
  def perform(%Oban.Job{args: %{"trigger" => trigger, "payload" => payload} = args, id: job_id}) do
    with {:ok, device, user} <- recipient(args) do
      user
      |> Notifications.push_now(
        device,
        String.to_existing_atom(trigger),
        payload,
        collapse_id(job_id)
      )
      |> settle(device)
    end
  end

  # The phone may have been turned off, or moved to someone else, since.
  defp recipient(%{"device_id" => device_id, "user_id" => user_id}) do
    device =
      PushDevice
      |> Ash.Query.filter(id == ^device_id and user_id == ^user_id)
      |> Ash.read_one!(authorize?: false)

    if device,
      do: {:ok, device, Ash.get!(User, user_id, authorize?: false)},
      else: {:cancel, "the phone is no longer registered to this person"}
  end

  # If Apple took a push and its answer was lost, the retry replaces it.
  defp collapse_id(nil), do: nil
  defp collapse_id(job_id), do: "job-#{job_id}"

  defp settle(result, _device) when result in [:sent, :skipped], do: :ok

  defp settle({:gone, since}, device) do
    Notifications.forget_push_device(device, since)
    {:cancel, "the app is no longer on this phone"}
  end

  defp settle({:refused, reason}, _device) do
    Logger.error("Apple refused a push notification: #{inspect(reason)}")
    {:cancel, reason}
  end

  defp settle({:error, reason}, _device) do
    Logger.warning("A push notification was not sent and will be retried: #{inspect(reason)}")
    {:error, reason}
  end
end
