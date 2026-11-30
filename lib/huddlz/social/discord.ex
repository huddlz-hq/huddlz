defmodule Huddlz.Social.Discord do
  @moduledoc """
  Discord through its `webhook.incoming` consent flow: Discord's own screen
  picks the server and channel and hands back a webhook for that channel.
  Webhook-only consent returns destination IDs, not destination names.
  Keep the IDs so people can distinguish places and open the actual channel.
  """

  @behaviour Huddlz.Social.Provider

  @authorize_url "https://discord.com/oauth2/authorize"
  @token_url "https://discord.com/api/oauth2/token"

  @impl true
  def authorize_url(config, state, redirect_uri) do
    @authorize_url <>
      "?" <>
      URI.encode_query(%{
        client_id: config[:client_id] || "",
        scope: "webhook.incoming",
        response_type: "code",
        state: state,
        redirect_uri: redirect_uri
      })
  end

  @impl true
  def exchange(config, code, redirect_uri, req_options) do
    form = [
      client_id: config[:client_id] || "",
      client_secret: config[:client_secret] || "",
      grant_type: "authorization_code",
      code: code,
      redirect_uri: redirect_uri
    ]

    case Req.post(@token_url, [form: form, retry: false, redirect: false] ++ req_options) do
      {:ok, %{status: 200, body: body}} -> place(body)
      {:ok, %{status: status}} -> {:error, {:status, status}}
      {:error, reason} -> {:error, reason}
    end
  end

  defp place(%{"webhook" => %{"url" => url, "guild_id" => guild_id, "channel_id" => channel_id}})
       when is_binary(url) and is_binary(guild_id) and is_binary(channel_id) do
    {:ok,
     %{
       workspace_name: "Server #{guild_id}",
       channel_name: "Channel #{channel_id}",
       discord_guild_id: guild_id,
       discord_channel_id: channel_id,
       webhook_url: url
     }}
  end

  defp place(_body), do: {:error, :no_webhook}

  @impl true
  def post(webhook_url, body, link, req_options) do
    payload = %{"content" => content(body, link), "allowed_mentions" => %{"parse" => []}}

    case Req.post(webhook_url, [json: payload, retry: false, redirect: false] ++ req_options) do
      {:ok, %{status: status}} when status in 200..299 -> :ok
      {:ok, %{status: status}} when status in [403, 404, 410] -> {:error, :revoked}
      {:ok, %{status: status}} -> {:error, {:status, status}}
      {:error, reason} -> {:error, reason}
    end
  end

  # Discord refuses content over 2,000 characters, counted as UTF-16 units.
  @limit 2000
  @ellipsis "…"

  # The link goes out exactly as huddlz made it. Only the words people wrote
  # are escaped, and when escaping makes them too long for the limit it is
  # those words that are shortened, never the link.
  defp content(body, nil), do: fit(body, @limit)

  defp content(body, link) do
    room = @limit - units(link) - 1

    # A link that leaves no room for a single word cannot be sent with one.
    # No address huddlz accepts for a group is that long; the words still go.
    if room > units(@ellipsis),
      do: fit(body, room) <> "\n" <> link,
      else: fit(body, @limit)
  end

  defp fit(body, room) do
    escaped = escape_markdown(body)

    if units(escaped) <= room,
      do: escaped,
      else: shorten(escaped, room - units(@ellipsis)) <> @ellipsis
  end

  # An escape and the character it escapes are kept or dropped together.
  defp shorten(escaped, room) do
    {kept, _used} =
      ~r/\\.|\X/us
      |> Regex.scan(escaped)
      |> Enum.reduce_while({[], 0}, fn [piece], {kept, used} ->
        size = units(piece)

        if used + size <= room,
          do: {:cont, {[piece | kept], used + size}},
          else: {:halt, {kept, used}}
      end)

    kept |> Enum.reverse() |> IO.iodata_to_binary()
  end

  defp units(text) do
    text |> :unicode.characters_to_binary(:utf8, :utf16) |> byte_size() |> div(2)
  end

  # Escape backslashes in the same pass as the markup they could otherwise unescape.
  # Dots and hyphens are ordinary text unless they could start a list.
  defp escape_markdown(text) do
    String.replace(text, ~r/[\\`*_~|<>\[\]#]|[-+.](?=\s)/u, &("\\" <> &1))
  end
end
