defmodule Huddlz.RulesCheck do
  @moduledoc """
  Reads words against the Code of Conduct and the Terms before anyone else does.

  A quick reader sees everything. Only what it objects to goes to a careful
  reader, and nothing is stopped unless both object. Claude can also decline to
  read something, for reasons of its own; that counts as objecting, but only a
  reader that saw danger brings in staff.

  Verdicts:

    * `:send` - the words go out
    * `:ask` - someone could read them badly, so the writer decides
    * `:block` - they break a rule; the writer can change them
    * `:alert` - a threat or a risk to a child; they are held and staff are told
      at once
    * `:later` - the readers can't be reached, so nobody knows yet

  `mix huddlz.rules_check` tries the readers on the examples in
  `test/support/rules_check_examples.md`. Run it after changing a model or the
  instructions.
  """

  alias Huddlz.RulesCheck.{Instructions, Reader}

  @type verdict :: :send | :ask | :block | :alert | :later
  @type t :: %{
          verdict: verdict(),
          rule: String.t() | nil,
          quote: String.t() | nil,
          readings: [Reader.reading()]
        }

  @doc """
  Checks `text`, written at `place`.

  `:rule` finishes the sentence "This looks like ...", and `:quote` is the part
  of the text that shows it. Either can be `nil`, whatever the verdict: a reader
  can object without naming a rule, and one that declines never does.

  `still_allowed?` is asked before each time the text leaves huddlz. Once it says
  no, the text goes nowhere else and the verdict is `:later`.
  """
  @spec check(String.t(), Instructions.place(), (-> boolean())) :: t()
  def check(text, place, still_allowed? \\ fn -> true end)
      when is_binary(text) and is_atom(place) do
    quick = Reader.read(:quick, text, place, still_allowed?)

    if quick.says in [:breaks, :danger, :declined] do
      careful = Reader.read(:careful, text, place, still_allowed?)
      answer(if(careful.says == :declined, do: quick, else: careful), [quick, careful])
    else
      answer(quick, [quick])
    end
  end

  @doc "Whether this server has the key it needs to ask the readers."
  @spec configured?() :: boolean()
  defdelegate configured?, to: Reader

  @doc """
  Whether words that break a rule are stopped. While the check is new they're the
  writer's to decide, like words that could be read badly, so that a wrong answer
  gets in nobody's way. Threats and risks to children are always held.
  """
  @spec blocks?() :: boolean()
  def blocks?, do: Application.fetch_env!(:huddlz, :rules_check_blocks)

  defp answer(reading, readings) do
    %{
      verdict: verdict(reading.says),
      rule: reading.rule,
      quote: reading.quote,
      readings: readings
    }
  end

  defp verdict(:fine), do: :send
  defp verdict(:unsure), do: :ask
  defp verdict(says) when says in [:breaks, :declined], do: :block
  defp verdict(:danger), do: :alert
  defp verdict(:nothing), do: :later
end
