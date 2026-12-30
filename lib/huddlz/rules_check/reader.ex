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

  @typedoc """
  What one reader made of the words. `:declined` means it would not answer
  because of what they say; `:nothing` means no usable answer came back.
  """
  @type reading :: %{
          model: String.t(),
          says: :fine | :unsure | :breaks | :danger | :declined | :nothing,
          rule: String.t() | nil,
          quote: String.t() | nil,
          why: String.t() | nil,
          tokens: {non_neg_integer(), non_neg_integer()}
        }

  @spec configured?() :: boolean()
  def configured?, do: is_binary(api_key()) and String.trim(api_key()) != ""

  @spec read(:quick | :careful, String.t(), Instructions.place()) :: reading()
  def read(reader, text, place) do
    if configured?(),
      do: ask(reader, text, place),
      else: nothing(@models[reader], "no API key")
  end

  defp ask(reader, text, place) do
    [
      url: @url,
      json: request(reader, text, place),
      headers: [
        {"x-api-key", api_key()},
        {"anthropic-version", "2026-10-21"},
        {"anthropic-beta", "server-side-fallback-2026-07-01"}
      ],
      redirect: false,
      receive_timeout: :timer.seconds(30),
      retry: &busy?/2,
      retry_log_level: false,
      max_retries: 2
    ]
    |> Keyword.merge(Application.get_env(:huddlz, :rules_check_req_options, []))
    |> Req.post()
    |> reading(@models[reader], text)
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

  defp busy?(_request, %Req.Response{status: status}), do: status in @busy
  defp busy?(_request, _exception), do: true

  defp reading({:ok, %{status: 200, body: %{"stop_reason" => "end_turn"} = body}}, model, text) do
    with %{"text" => json} <- last_text(body),
         {:ok, %{"says" => says} = answer} when is_map_key(@says, says) <- Jason.decode(json) do
      %{
        model: model,
        says: @says[says],
        rule: answer["rule"],
        quote: if(written?(answer["quote"], text), do: answer["quote"]),
        why: answer["why"],
        tokens: tokens(body)
      }
    else
      _ -> nothing(model, "unreadable answer", tokens(body))
    end
  end

  defp reading({:ok, %{status: 200, body: %{"stop_reason" => "refusal"} = body}}, model, _text),
    do: %{nothing(model) | says: :declined, tokens: tokens(body)}

  defp reading({:ok, %{status: 200, body: %{"stop_reason" => reason} = body}}, model, _text),
    do: nothing(model, reason, tokens(body))

  defp reading({:ok, %{status: status}}, model, _text), do: nothing(model, status)

  defp reading({:error, exception}, model, _text),
    do: nothing(model, Exception.message(exception))

  # Says what went wrong, never what the words were.
  defp nothing(model, reason, tokens \\ {0, 0}) do
    Logger.warning("Rules check: no answer from #{model} (#{reason})")
    %{nothing(model) | tokens: tokens}
  end

  defp nothing(model),
    do: %{model: model, says: :nothing, rule: nil, quote: nil, why: nil, tokens: {0, 0}}

  defp last_text(body),
    do: (body["content"] || []) |> Enum.filter(&(&1["type"] == "text")) |> List.last()

  defp written?(quote, text), do: is_binary(quote) and quote != "" and text =~ quote

  defp tokens(%{"usage" => %{"input_tokens" => input, "output_tokens" => output}}),
    do: {input, output}

  defp tokens(_body), do: {0, 0}

  defp api_key, do: Application.get_env(:huddlz, :anthropic, [])[:api_key]
end
