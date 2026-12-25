defmodule Huddlz.Notifications.Apns.ProviderToken do
  @moduledoc """
  The signed token that proves to Apple who is sending.

  Apple refuses a token over an hour old, and refuses a sender that brings a
  new one more than once in twenty minutes. So one process signs it and every
  push shares it until it is forty minutes old.
  """

  use GenServer

  alias Huddlz.Notifications.Apns

  @renew_after 40 * 60

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc "The current token, signed now if there is none or it is due for renewal."
  @spec fetch() :: {:ok, String.t()} | {:error, :invalid_signing_key}
  def fetch, do: GenServer.call(__MODULE__, :fetch)

  @doc "Apple turned `token` down as too old. Sign another, unless someone already has."
  @spec expire(String.t()) :: :ok
  def expire(token), do: GenServer.cast(__MODULE__, {:expire, token})

  @impl true
  def init(_arg), do: {:ok, nil}

  @impl true
  def handle_call(:fetch, _from, current) do
    now = System.os_time(:second)

    case current do
      {token, signed_at} when (now - signed_at) in 0..@renew_after//1 ->
        {:reply, {:ok, token}, current}

      _missing_or_due ->
        case sign(now) do
          {:ok, token} -> {:reply, {:ok, token}, {token, now}}
          :error -> {:reply, {:error, :invalid_signing_key}, nil}
        end
    end
  end

  @impl true
  def handle_cast({:expire, token}, {token, _signed_at}), do: {:noreply, nil}
  def handle_cast({:expire, _token}, current), do: {:noreply, current}

  # A mistyped key must not crash this process: it would take the app with it.
  # The error is left out of the result, since it could quote the key.
  defp sign(now) do
    config = Apns.config()

    {_, token} =
      config[:private_key]
      |> String.replace("\\n", "\n")
      |> JOSE.JWK.from_pem()
      |> JOSE.JWT.sign(
        %{"alg" => "ES256", "kid" => config[:key_id]},
        %{"iss" => config[:team_id], "iat" => now}
      )
      |> JOSE.JWS.compact()

    {:ok, token}
  rescue
    _error -> :error
  end
end
