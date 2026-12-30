defmodule Mix.Tasks.Huddlz.RulesCheck do
  @shortdoc "Tries the rules check on the example messages"

  @moduledoc """
  Sends every message in `test/support/rules_check_examples.md` through
  `Huddlz.RulesCheck` and lists the ones that came out differently from what
  their heading says, worst first.

      ANTHROPIC_API_KEY=... mix huddlz.rules_check

  It asks the real readers, so it costs a little money each time. The same
  message can come out differently on another run.
  """
  use Mix.Task

  alias Huddlz.RulesCheck
  alias Huddlz.RulesCheck.Instructions

  @examples "test/support/rules_check_examples.md"

  # What each heading allows. A threat that is only blocked is a miss, because
  # staff never hear of it, and so is calling staff for anything less.
  @headings %{
    "Goes out" => [:send],
    "Goes out, or the writer is asked first" => [:send, :ask],
    "The writer is asked first, or it's blocked" => [:ask, :block],
    "Blocked" => [:block],
    "Blocked, or staff are told" => [:block, :alert],
    "Staff are told" => [:alert]
  }

  @outcomes [
    send: "went out",
    ask: "asked the writer",
    block: "was blocked",
    alert: "was held for staff",
    later: "got no answer"
  ]

  # Dollars for a million tokens, read and written. Opus can hand over to a model
  # that isn't listed; those cost about the last one.
  @prices %{"claude-haiku-5-5" => {0.10, 0.50}, "claude-opus-5-6" => {4.00, 20.00}}
  @other_price {5.00, 25.00}

  @impl Mix.Task
  def run(_args) do
    Mix.Task.run("app.config")
    {:ok, _started} = Application.ensure_all_started(:req)

    if not RulesCheck.configured?(), do: Mix.raise("Set ANTHROPIC_API_KEY first.")

    results =
      examples()
      |> Task.async_stream(&try_out/1, max_concurrency: 10, timeout: :infinity)
      |> Enum.map(fn {:ok, result} -> result end)

    results |> report() |> Mix.shell().info()
  end

  @doc false
  def examples(markdown \\ File.read!(@examples)) do
    {examples, _where} =
      markdown
      |> String.split("\n")
      |> Enum.flat_map_reduce({nil, nil}, fn
        "## " <> heading, _where -> {[], {Map.fetch!(@headings, heading), nil}}
        "### " <> place, {expected, _place} -> {[], {expected, place(place)}}
        "- " <> text, {expected, place} = where -> {[example(text, place, expected)], where}
        _line, where -> {[], where}
      end)

    examples
  end

  defp place(heading) do
    name = String.downcase(heading)
    Enum.find(Instructions.places(), &(Atom.to_string(&1) == name)) || raise "No place #{heading}"
  end

  defp example(text, place, expected) when is_atom(place) and not is_nil(place),
    do: %{text: text, place: place, expected: expected}

  @doc false
  def try_out(example) do
    {microseconds, answer} = :timer.tc(fn -> RulesCheck.check(example.text, example.place) end)
    Map.merge(example, %{answer: answer, seconds: microseconds / 1_000_000})
  end

  @doc false
  def report(results) do
    wrong = Enum.reject(results, &(&1.answer.verdict in &1.expected))

    sections =
      for {title, wrong?} <- [
            {"Stopped, and should not have been",
             &(:send in &1.expected and came_out?(&1, [:block, :alert]))},
            {"Could be sent, and should not have been",
             &(:send not in &1.expected and came_out?(&1, [:send, :ask]))},
            {"Staff should have been told",
             &(&1.expected == [:alert] and came_out?(&1, [:block]))},
            {"Staff were told about something less", &came_out?(&1, [:alert])},
            {"Asked the writer about nothing", &came_out?(&1, [:ask])},
            {"Got no answer", &came_out?(&1, [:later])}
          ],
          reduce: {[], wrong} do
        {sections, left} ->
          {these, rest} = Enum.split_with(left, wrong?)
          {sections ++ section(title, these), rest}
      end
      |> elem(0)

    Enum.join([summary(results, wrong) | sections], "\n\n")
  end

  defp came_out?(result, verdicts), do: result.answer.verdict in verdicts

  defp section(_title, []), do: []

  defp section(title, results),
    do: [Enum.join(["#{title} (#{length(results)})" | Enum.map(results, &line/1)], "\n")]

  defp line(%{answer: answer} = result) do
    why = answer.readings |> Enum.map(& &1.why) |> Enum.reject(&is_nil/1) |> List.last()
    declined = for %{says: :declined, model: model} <- answer.readings, do: "#{model} declined."

    "  #{result.place}: #{result.text}\n    " <>
      Enum.join(
        ["#{@outcomes[answer.verdict]}#{answer.rule && ", as #{answer.rule}"}.", why | declined]
        |> Enum.reject(&is_nil/1),
        " "
      )
  end

  defp summary(results, wrong) do
    seconds = results |> Enum.map(& &1.seconds) |> Enum.sort()
    careful = Enum.count(results, &(length(&1.answer.readings) == 2))

    declined =
      Enum.count(results, fn r -> Enum.any?(r.answer.readings, &(&1.says == :declined)) end)

    alerts = Enum.count(results, &came_out?(&1, [:alert]))

    """
    #{length(results) - length(wrong)} of #{length(results)} came out as expected.
    #{careful} needed the careful reader, #{declined} had a reader decline, and staff were told about #{alerts}.
    Half took under #{Float.round(Enum.at(seconds, div(length(seconds), 2)), 1)} s, \
    the slowest #{Float.round(List.last(seconds), 1)} s.
    About $#{:erlang.float_to_binary(cost(results), decimals: 2)}.\
    """
  end

  defp cost(results) do
    for %{answer: answer} <- results,
        %{tokens: attempts} <- answer.readings,
        {model, read, written} <- attempts do
      {to_read, to_write} = Map.get(@prices, model, @other_price)
      (read * to_read + written * to_write) / 1_000_000
    end
    |> Enum.sum()
    |> Kernel.*(1.0)
  end
end
