defmodule Huddlz.RulesCheck.Reader do
  @moduledoc """
  Asks Claude what some words do under the rules.

  See https://platform.claude.com/docs/en/api/messages
  """

  alias Huddlz.RulesCheck.Instructions

  require Logger

  @url "https://api.anthropic.com/v1/messages"

  # The cheapest one there is. On the examples it does as well in one reading as with a
  # larger model reading what it objects to, for a fifteenth of the price.
  @model "claude-haiku-5-5"
  @says %{"fine" => :fine, "unsure" => :unsure, "breaks" => :breaks, "danger" => :danger}

  # 529 is Anthropic's "overloaded".
  @busy [408, 429, 500, 502, 503, 504, 529]
  @pause 500
  @longest_wait :timer.seconds(5)

  @typedoc """
  What Claude made of the words. `:declined` means it would not answer because of
  what they say; `:nothing` means no usable answer came back. `:tokens` is how much
  it read and wrote.
  """
  @type reading :: %{
          says: :fine | :unsure | :breaks | :danger | :declined | :nothing,
          rule: String.t() | nil,
          quote: String.t() | nil,
          why: String.t() | nil,
          tokens: {non_neg_integer(), non_neg_integer()} | nil
        }

  @spec configured?() :: boolean()
  def configured?, do: is_binary(api_key()) and String.trim(api_key()) != ""

  @spec read(String.t(), Instructions.place(), (-> boolean())) :: reading()
  def read(text, place, still_allowed? \\ fn -> true end)
      when is_binary(text) and is_atom(place) do
    if configured?(),
      do: ask(text, place, still_allowed?),
      else: nothing("no API key")
  end

  defp ask(text, place, still_allowed?) do
    body = text |> request(place) |> Jason.encode!()

    [
      url: @url,
      body: &leave(&1, body, still_allowed?),
      headers: [
        {"content-type", "application/json"},
        {"content-length", "#{byte_size(body)}"},
        {"x-api-key", api_key()},
        {"anthropic-version", "2026-10-21"}
      ],
      redirect: false,
      receive_timeout: :timer.seconds(20),
      retry: &again?/2,
      retry_log_level: false,
      max_retries: 1
    ]
    |> Keyword.merge(Application.get_env(:huddlz, :rules_check_req_options, []))
    |> Req.new()
    |> Req.Request.prepend_request_steps(another_try: &Req.Request.put_private(&1, :left, false))
    |> Req.post()
    |> reading(text)
  end

  # Asked for once there's a connection for it to leave by, since waiting for one takes
  # time, and again for another try.
  defp leave(request, body, still_allowed?) do
    cond do
      Req.Request.get_private(request, :left) ->
        {:done, request}

      still_allowed?.() ->
        {:data, body, Req.Request.put_private(request, :left, true)}

      true ->
        {:halt, request}
    end
  end

  defp request(text, place) do
    %{
      model: @model,
      # Thinking counts too, so this is far more than the answer needs.
      max_tokens: 4_000,
      system: Instructions.system(),
      output_config: %{
        effort: "medium",
        format: %{type: "json_schema", schema: Instructions.answer_schema()}
      },
      messages: [%{role: "user", content: Instructions.message(text, place)}]
    }
  end

  # Anthropic says when asking again is no use, and how long to wait. Whoever
  # asked can't wait long, so a longer wait counts as no answer.
  defp again?(_request, %Req.Response{status: status} = response) do
    again? =
      case Req.Response.get_header(response, "x-should-retry") do
        ["true"] -> true
        ["false"] -> false
        _ -> status in @busy
      end

    wait = wait(Req.Response.get_header(response, "retry-after"))
    again? and wait <= @longest_wait and {:delay, wait}
  end

  defp again?(_request, %Req.TransportError{}), do: {:delay, @pause}
  defp again?(_request, _exception), do: false

  defp wait([]), do: @pause

  # A wait we can't read is one we can't keep. Atoms sort after every number.
  defp wait([seconds | _]) do
    case Integer.parse(seconds) do
      {seconds, ""} when seconds >= 0 -> :timer.seconds(seconds)
      _ -> :infinity
    end
  end

  defp reading({:ok, %{status: 200, body: %{"stop_reason" => "end_turn"} = body}}, text) do
    case answer(body, text) do
      {:ok, answer} -> Map.merge(blank(body), answer)
      :error -> nothing("unreadable answer", body)
    end
  end

  defp reading({:ok, %{status: 200, body: %{"stop_reason" => "refusal"} = body}}, _text),
    do: %{blank(body) | says: :declined}

  defp reading({:ok, %{status: 200, body: %{"stop_reason" => reason} = body}}, _text)
       when is_binary(reason),
       do: nothing(reason, body)

  defp reading({:ok, %{status: status, body: %{"error" => %{"type" => type}}}}, _text)
       when is_binary(type),
       do: nothing("#{status} #{type}")

  defp reading({:ok, %{status: nil}}, _text), do: nothing("no longer allowed")
  defp reading({:ok, %{status: status}}, _text), do: nothing(status)
  defp reading({:error, exception}, _text), do: nothing(Exception.message(exception))

  # Says what went wrong, never what the words were.
  defp nothing(reason, body \\ %{}) do
    Logger.warning("Rules check: no answer from #{@model} (#{reason})")
    blank(body)
  end

  defp blank(body),
    do: %{says: :nothing, rule: nil, quote: nil, why: nil, tokens: tokens(body["usage"])}

  # What it says decides; a rule or a quote on fine words means nothing.
  defp answer(body, text) do
    with json when is_binary(json) <- last_text(body),
         {:ok, %{"says" => says, "rule" => rule, "quote" => quote, "why" => why}}
         when is_binary(says) and is_binary(why) <- Jason.decode(json),
         {:ok, says} <- Map.fetch(@says, String.downcase(says)) do
      if says == :fine,
        do: {:ok, %{says: says, why: why}},
        else:
          {:ok,
           %{says: says, why: why, rule: Instructions.rule(rule), quote: written(quote, text)}}
    else
      _ -> :error
    end
  end

  defp last_text(body) do
    texts = for %{"type" => "text", "text" => text} <- List.wrap(body["content"]), do: text
    List.last(texts)
  end

  defp written(quote, text) when is_binary(quote) and quote != "",
    do: if(text =~ quote, do: quote)

  defp written(_quote, _text), do: nil

  defp tokens(%{"input_tokens" => read, "output_tokens" => wrote})
       when is_integer(read) and read >= 0 and is_integer(wrote) and wrote >= 0,
       do: {read, wrote}

  defp tokens(_usage), do: nil

  defp api_key, do: Application.get_env(:huddlz, :anthropic, [])[:api_key]
end
