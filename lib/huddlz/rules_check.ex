defmodule Huddlz.RulesCheck do
  @moduledoc """
  Reads words against the Code of Conduct and the Terms before anyone else does.

  A quick reader sees everything. Only what it says breaks a rule goes to a
  careful reader, and nothing is blocked unless the careful one agrees.

  Verdicts:

    * `:send` - the words go out
    * `:ask` - someone could read them badly, so the writer decides
    * `:block` - they break a rule; the writer can change them
    * `:alert` - a threat or a risk to a child, or words no reader will touch;
      they are held and staff are told at once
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
  of the text that shows it, when the reader pointed at one.
  """
  @spec check(String.t(), Instructions.place()) :: t()
  def check(text, place) do
    quick = Reader.read(:quick, text, place)

    if quick.says in [:breaks, :danger, :declined] do
      careful = Reader.read(:careful, text, place)
      answer(careful, [quick, careful])
    else
      answer(quick, [quick])
    end
  end

  @doc "Whether this server has the key it needs to ask the readers."
  @spec configured?() :: boolean()
  defdelegate configured?, to: Reader

  defp answer(last, readings) do
    %{verdict: verdict(last.says), rule: last.rule, quote: last.quote, readings: readings}
  end

  defp verdict(:fine), do: :send
  defp verdict(:unsure), do: :ask
  defp verdict(:breaks), do: :block
  defp verdict(says) when says in [:danger, :declined], do: :alert
  defp verdict(:nothing), do: :later
end
