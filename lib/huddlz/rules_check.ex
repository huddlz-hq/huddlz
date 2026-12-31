defmodule Huddlz.RulesCheck do
  @moduledoc """
  Reads words against the Code of Conduct and the Terms before anyone else does.

  One small model reads everything once, so that reading every message stays
  cheap. Claude can also decline to read something, for reasons of its own. Those
  words are stopped too, but staff aren't told.

  Verdicts:

    * `:send` - the words go out, even if someone could read them badly. People can
      report what they think breaks a rule
    * `:block` - they break a rule; the writer can change them
    * `:alert` - a threat or a risk to a child; they are held and staff are told
      at once
    * `:later` - the reader can't be reached, so nobody knows yet

  `mix huddlz.rules_check` tries the reader on the examples in
  `test/support/rules_check_examples.md`. Run it after changing the model or the
  instructions.
  """

  alias Huddlz.RulesCheck.{Instructions, Reader}

  @type verdict :: :send | :block | :alert | :later
  @type t :: %{
          verdict: verdict(),
          rule: String.t() | nil,
          quote: String.t() | nil,
          reading: Reader.reading()
        }

  @doc """
  Checks `text`, written at `place`.

  `:rule` finishes the sentence "This looks like ...", and `:quote` is the part
  of the text that shows it. Either can be `nil`, whatever the verdict: the reader
  can object without naming a rule, and when it declines it never does.
  """
  @spec check(String.t(), Instructions.place()) :: t()
  def check(text, place) when is_binary(text) and is_atom(place) do
    reading = Reader.read(text, place)

    %{
      verdict: verdict(reading.says),
      rule: reading.rule,
      quote: reading.quote,
      reading: reading
    }
  end

  @doc "Whether this server has the key it needs to ask the reader."
  @spec configured?() :: boolean()
  defdelegate configured?, to: Reader

  defp verdict(says) when says in [:fine, :unsure], do: :send
  defp verdict(says) when says in [:breaks, :declined], do: :block
  defp verdict(:danger), do: :alert
  defp verdict(:nothing), do: :later
end
