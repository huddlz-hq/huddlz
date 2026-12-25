defmodule Huddlz.Notifications.Apns do
  @moduledoc """
  Sends one notification to one iPhone through the Apple Push Notification
  service, and says what Apple's answer means for the phone.

  See https://developer.apple.com/documentation/usernotifications/sending-notification-requests-to-apns
  """

  alias Huddlz.Notifications.Apns.ProviderToken
  alias Huddlz.Notifications.Push.Message
  alias Huddlz.Notifications.PushDevice

  @hosts %{
    production: "https://api.push.apple.com",
    sandbox: "https://api.sandbox.push.apple.com"
  }

  # How long Apple holds a notification for a phone that is off or offline.
  @keep_seconds 24 * 60 * 60

  @type result ::
          :sent
          | {:gone, DateTime.t() | nil}
          | {:refused, term()}
          | {:busy, term()}
          | {:error, term()}

  @doc "Whether this server has the Apple key it needs to send anything."
  @spec configured?() :: boolean()
  def configured? do
    Enum.all?([:key_id, :team_id, :private_key, :topic], fn key ->
      value = config()[key]
      is_binary(value) and String.trim(value) != ""
    end)
  end

  @doc false
  def config, do: Application.get_env(:huddlz, :apns, [])

  @doc """
  Send `message` to `device`.

    * `:sent` — Apple took it
    * `{:gone, since}` — the app is no longer on that phone, as of `since`
      when Apple says
    * `{:refused, reason}` — sending the same thing again would not help
    * `{:busy, reason}` — Apple cannot take it now, and wants to be left alone
      for a while before the next try
    * `{:error, reason}` — it may work if tried again

  `:collapse_id` names the notification: a repeat of one the phone already
  shows replaces it instead of appearing twice.
  """
  @spec push(Message.t(), PushDevice.t(), keyword()) :: result()
  def push(%Message{} = message, %PushDevice{platform: :ios} = device, opts \\ []) do
    case ProviderToken.fetch() do
      {:ok, provider_token} ->
        (Map.fetch!(@hosts, device.environment) <> "/3/device/" <> device.token)
        |> Req.post(request(message, provider_token, opts[:collapse_id]))
        |> interpret(provider_token)

      # The server's key is mistyped, and stays so until someone corrects it.
      {:error, reason} ->
        {:refused, reason}
    end
  end

  defp request(message, provider_token, collapse_id) do
    [
      json: payload(message),
      headers:
        [
          {"authorization", "bearer " <> provider_token},
          {"apns-topic", config()[:topic]},
          {"apns-push-type", "alert"},
          {"apns-priority", "10"},
          {"apns-expiration", message |> expires_at() |> DateTime.to_unix() |> to_string()}
        ] ++ if(collapse_id, do: [{"apns-collapse-id", collapse_id}], else: []),
      # Apple accepts HTTP/2 only. The queue retries, with longer waits.
      connect_options: [protocols: [:http2], timeout: 10_000],
      receive_timeout: 10_000,
      retry: false,
      redirect: false,
      # Apple's answers are JSON that does not say so in a content type.
      decode_body: false
    ] ++ req_options()
  end

  defp payload(message) do
    aps =
      %{alert: %{title: message.title, body: message.body}, sound: "default"}
      |> then(&if message.thread, do: Map.put(&1, "thread-id", message.thread), else: &1)

    Map.put(message.opens, :aps, aps)
  end

  defp expires_at(%Message{expires_at: %DateTime{} = at}), do: at
  defp expires_at(_message), do: DateTime.add(DateTime.utc_now(), @keep_seconds, :second)

  defp interpret({:ok, %{status: 200}}, _provider_token), do: :sent

  defp interpret({:ok, %{status: status, body: body}}, provider_token) do
    details = details(body)
    reason = details["reason"] || status
    if reason == "ExpiredProviderToken", do: ProviderToken.expire(provider_token)

    verdict(status, reason, details)
  end

  defp interpret({:error, reason}, _provider_token), do: {:error, reason}

  defp verdict(410, _reason, details), do: {:gone, gone_since(details["timestamp"])}
  defp verdict(400, "BadDeviceToken", _details), do: {:gone, nil}

  # `interpret/2` dropped the old signature, so the next try makes a new one.
  defp verdict(403, "ExpiredProviderToken" = reason, _details), do: {:error, reason}

  defp verdict(status, reason, _details) when status == 429 or status >= 500,
    do: {:busy, reason}

  defp verdict(_status, reason, _details), do: {:refused, reason}

  defp details(body) do
    case Jason.decode(body) do
      {:ok, %{} = details} -> details
      _ -> %{}
    end
  end

  defp gone_since(milliseconds) when is_integer(milliseconds) do
    case DateTime.from_unix(milliseconds, :millisecond) do
      {:ok, since} -> since
      _ -> nil
    end
  end

  defp gone_since(_missing), do: nil

  # Tests route the calls through Req.Test.
  defp req_options do
    case Application.get_env(:huddlz, :apns_req_plug) do
      nil -> []
      plug -> [plug: plug]
    end
  end
end
