defmodule Huddlz.Notifications.PushWorker do
  @moduledoc """
  Oban worker that sends one notification to one phone.

  Each phone has its own job, queued by `Huddlz.Notifications.PushFanOutWorker`,
  so retrying one never repeats a notification on another. Whether the person
  should still get it is decided when the job runs, by
  `Huddlz.Notifications.push_message/3`, as it is for email.
  """

  use Oban.Worker,
    queue: :push,
    max_attempts: 5,
    unique: [period: 60]

  alias Huddlz.Accounts.User
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Apns
  alias Huddlz.Notifications.PushDevice
  alias Huddlz.Notifications.Triggers

  require Ash.Query
  require Logger

  # Apple asks for at least 15 minutes after trouble of its own. Anything else,
  # such as a dropped connection, is worth trying again within the minute.
  @impl true
  def backoff(%Oban.Job{unsaved_error: %{reason: %{reason: {:error, {:busy, _}}}}} = job),
    do: job.attempt * 15 * 60

  def backoff(job), do: super(job)

  @impl true
  def perform(%Oban.Job{args: %{"trigger" => trigger, "payload" => payload} = args, id: job_id}) do
    # The phone comes last, right before the push goes out: it may have been
    # turned off, or moved to someone else, at any point until then.
    with %User{} = user <-
           Ash.get!(User, args["user_id"], authorize?: false, not_found_error?: false),
         {:ok, trigger} <- Triggers.from_key(trigger),
         {:ok, message} <- Notifications.push_message(user, trigger, payload),
         %PushDevice{} = device <- registered_phone(args) do
      message |> Apns.push(device, collapse_id: collapse_id(job_id)) |> settle(device)
    else
      :skipped -> :ok
      :error -> {:cancel, "unknown trigger"}
      nil -> {:cancel, "the phone is no longer registered to this person"}
    end
  end

  defp registered_phone(%{"device_id" => device_id, "user_id" => user_id}) do
    PushDevice
    |> Ash.Query.filter(id == ^device_id and user_id == ^user_id)
    |> Ash.read_one!(authorize?: false)
  end

  # If Apple took a push and its answer was lost, the retry replaces it.
  defp collapse_id(nil), do: nil
  defp collapse_id(job_id), do: "job-#{job_id}"

  defp settle(:sent, _device), do: :ok

  defp settle({:gone, since}, device) do
    Notifications.forget_push_device(device, since)
    {:cancel, "the app is no longer on this phone"}
  end

  defp settle({:refused, reason}, _device) do
    Logger.error("Apple refused a push notification: #{inspect(reason)}")
    {:cancel, reason}
  end

  defp settle({:busy, reason}, _device) do
    Logger.warning("Apple could not take a push notification for now: #{inspect(reason)}")
    {:error, {:busy, reason}}
  end

  defp settle({:error, reason}, _device) do
    Logger.warning("A push notification was not sent and will be retried: #{inspect(reason)}")
    {:error, reason}
  end
end
