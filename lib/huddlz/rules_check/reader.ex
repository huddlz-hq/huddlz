defmodule Huddlz.RulesCheck.Reader do
  @moduledoc """
  Asks Claude what some words do under the rules.

  See https://platform.claude.com/docs/en/api/messages
  """

  alias Huddlz.RulesCheck.Instructions

  require Logger

  @url "https://api.anthropic.com/v1/messages"

  @models %{quick: "claude-haiku-5-5", careful: "claude-opus-5-6"}
  @says %{"fine" => :fine, "unsure" => :unsure, "breaks" => :breaks, "danger" => :danger}

  # 529 is Anthropic's "overloaded".
  @busy [408, 429, 500, 502, 503, 504, 529]
  @pause 500
  @longest_wait :timer.seconds(5)

  @typedoc """
  What one reader made of the words. `:declined` means Claude would not answer
  because of what they say; `:nothing` means no usable answer came back. `:model`
  is the one that answered, and `:tokens` lists what each model read and wrote,
  because one that declines can hand over to another.
  """
  @type reading :: %{
          model: String.t(),
          says: :fine | :unsure | :breaks | :danger | :declined | :nothing,
          rule: String.t() | nil,
          quote: String.t() | nil,
          why: String.t() | nil,
          tokens: [{String.t(), non_neg_integer(), non_neg_integer()}]
        }

  @spec configured?() :: boolean()
  def configured?, do: is_binary(api_key()) and String.trim(api_key()) != ""

  @spec read(:quick | :careful, String.t(), Instructions.place(), (-> boolean())) :: reading()
  def read(reader, text, place, still_allowed? \\ fn -> true end)
      when is_binary(text) and is_atom(place) do
    if configured?(),
      do: ask(reader, text, place, still_allowed?),
      else: nothing(@models[reader], "no API key")
  end

  defp ask(reader, text, place, still_allowed?) do
    body = reader |> request(text, place) |> Jason.encode!()

    [
      url: @url,
      body: &leave(&1, body, still_allowed?),
      headers: [
        {"content-type", "application/json"},
        {"content-length", "#{byte_size(body)}"},
        {"x-api-key", api_key()},
        {"anthropic-version", "2026-10-21"},
        {"anthropic-beta", "server-side-fallback-2026-07-01"}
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
    |> reading(@models[reader], text)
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

  defp request(:quick, text, place), do: request(@models.quick, "low", text, place)

  # A model that declines hands over to another one, where Anthropic offers it.
  defp request(:careful, text, place),
    do: @models.careful |> request("medium", text, place) |> Map.put(:fallbacks, "default")

  defp request(model, effort, text, place) do
    %{
      model: model,
      # Thinking counts too, so this is far more than the answer needs.
      max_tokens: 4_000,
      system: Instructions.system(),
      output_config: %{
        effort: effort,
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

  defp reading({:ok, %{status: 200, body: %{"stop_reason" => "end_turn"} = body}}, model, text) do
    case answer(body, text) do
      {:ok, answer} -> model |> blank(body) |> Map.merge(answer)
      :error -> nothing(model, "unreadable answer", body)
    end
  end

  defp reading({:ok, %{status: 200, body: %{"stop_reason" => "refusal"} = body}}, model, _text),
    do: %{blank(model, body) | says: :declined}

  defp reading({:ok, %{status: 200, body: %{"stop_reason" => reason} = body}}, model, _text)
       when is_binary(reason),
       do: nothing(model, reason, body)

  defp reading({:ok, %{status: status, body: %{"error" => %{"type" => type}}}}, model, _text)
       when is_binary(type),
       do: nothing(model, "#{status} #{type}")

  defp reading({:ok, %{status: nil}}, model, _text), do: nothing(model, "no longer allowed")
  defp reading({:ok, %{status: status}}, model, _text), do: nothing(model, status)

  defp reading({:error, exception}, model, _text),
    do: nothing(model, Exception.message(exception))

  # Says what went wrong, never what the words were.
  defp nothing(model, reason, body \\ %{}) do
    Logger.warning("Rules check: no answer from #{model} (#{reason})")
    blank(model, body)
  end

  defp blank(model, body) do
    model = named(body, model)

    %{
      model: model,
      says: :nothing,
      rule: nil,
      quote: nil,
      why: nil,
      tokens: tokens(body["usage"], model)
    }
  end

  defp named(%{"model" => model}, _asked) when is_binary(model), do: model
  defp named(_reply, asked), do: asked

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

  defp tokens(%{"iterations" => [_ | _] = attempts}, model),
    do: Enum.flat_map(attempts, &attempt(&1, model))

  defp tokens(usage, model), do: attempt(usage, model)

  defp attempt(%{"input_tokens" => read, "output_tokens" => wrote} = usage, model)
       when is_integer(read) and read >= 0 and is_integer(wrote) and wrote >= 0,
       do: [{named(usage, model), read, wrote}]

  defp attempt(_usage, _model), do: []

  defp api_key, do: Application.get_env(:huddlz, :anthropic, [])[:api_key]
end
