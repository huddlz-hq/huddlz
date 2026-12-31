defmodule Huddlz.BotCheck do
  @moduledoc """
  Tells people from bots with Cloudflare Turnstile. The browser gets an answer from
  Cloudflare, and this asks Cloudflare what the answer is worth.

  See https://developers.cloudflare.com/turnstile/get-started/server-side-validation/
  """

  require Logger

  @url "https://challenges.cloudflare.com/turnstile/v0/siteverify"

  @doc "Whether this server has the keys it needs to check anyone."
  @spec configured?() :: boolean()
  def configured?, do: Enum.all?([site_key(), secret_key()], &(&1 not in [nil, ""]))

  @doc "The key a page shows the check with."
  @spec site_key() :: String.t() | nil
  def site_key, do: keys()[:site_key]

  @doc """
  Whether the answer came from a person. Each answer counts once.

  While Cloudflare can't say, everyone passes: a few bots are better than nobody
  being able to sign up.
  """
  @spec person?(String.t() | nil) :: boolean()
  def person?(answer) do
    [
      url: @url,
      form: [secret: secret_key(), response: answer],
      receive_timeout: :timer.seconds(5),
      retry: false
    ]
    |> Keyword.merge(Application.get_env(:huddlz, :bot_check_req_options, []))
    |> Req.post()
    |> case do
      {:ok, %{body: %{"success" => true}}} ->
        true

      {:ok, %{body: %{"success" => false} = body}} ->
        Logger.info("Bot check: turned away (#{inspect(body["error-codes"])})")
        false

      no_answer ->
        Logger.warning("Bot check: no answer from Cloudflare (#{why(no_answer)})")
        true
    end
  end

  defp why({:ok, %{status: status}}), do: status
  defp why({:error, exception}), do: Exception.message(exception)

  defp secret_key, do: keys()[:secret_key]
  defp keys, do: Application.get_env(:huddlz, :turnstile, [])
end
