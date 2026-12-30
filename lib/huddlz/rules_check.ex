defmodule Huddlz.RulesCheck do
  @moduledoc """
  Reads words against the Code of Conduct and the Terms before anyone else does.

  One small model reads everything once, so that reading every message stays
  cheap. Claude can also decline to read something, for reasons of its own. Those
  words are stopped too, but staff aren't told.

  Verdicts:

    * `:send` - the words go out
    * `:ask` - someone could read them badly, so the writer decides
    * `:block` - they break a rule; the writer can change them
    * `:alert` - a threat or a risk to a child; they are held and staff are told
      at once
    * `:later` - the reader can't be reached, or not in time, so nobody knows yet

  `mix huddlz.rules_check` tries the reader on the examples in
  `test/support/rules_check_examples.md`. Run it after changing the model or the
  instructions.
  """

  alias Huddlz.RulesCheck.{Instructions, Reader}

  @longest :timer.seconds(30)

  @type verdict :: :send | :ask | :block | :alert | :later
  @type t :: %{
          verdict: verdict(),
          rule: String.t() | nil,
          quote: String.t() | nil,
          reading: Reader.reading() | nil
        }

  @doc """
  Checks `text`, written at `place`.

  It takes `longest/0` at most. Without an answer by then the verdict is `:later`.

  `:rule` finishes the sentence "This looks like ...", and `:quote` is the part
  of the text that shows it. Either can be `nil`, whatever the verdict: the reader
  can object without naming a rule, and when it declines it never does.

  Options:

    * `:still_allowed?` - asked before each time the text leaves huddlz, as another try
      sends it again. Once it says no, the text goes nowhere else and the verdict is
      `:later`.
    * `:within` - how many milliseconds to give it instead
  """
  @spec check(String.t(), Instructions.place(), keyword()) :: t()
  def check(text, place, opts \\ []) when is_binary(text) and is_atom(place) do
    still_allowed? = Keyword.get(opts, :still_allowed?, fn -> true end)
    within = Keyword.get(opts, :within, @longest)
    reading = Task.async(fn -> attempt(fn -> Reader.read(text, place, still_allowed?) end) end)

    case Task.yield(reading, within) || Task.shutdown(reading, :brutal_kill) do
      {:ok, {:done, reading}} -> answer(reading)
      {:ok, {:failed, kind, reason, trace}} -> :erlang.raise(kind, reason, trace)
      {:exit, reason} -> exit(reason)
      nil -> %{verdict: :later, rule: nil, quote: nil, reading: nil}
    end
  end

  # What goes wrong while reading is for whoever asked for it to deal with.
  defp attempt(work) do
    {:done, work.()}
  catch
    kind, reason -> {:failed, kind, reason, __STACKTRACE__}
  end

  @doc "The longest a check takes, in milliseconds. Someone is waiting for it."
  @spec longest() :: pos_integer()
  def longest, do: @longest

  @doc "Whether this server has the key it needs to ask the reader."
  @spec configured?() :: boolean()
  defdelegate configured?, to: Reader

  defp answer(reading) do
    %{
      verdict: verdict(reading.says),
      rule: reading.rule,
      quote: reading.quote,
      reading: reading
    }
  end

  defp verdict(:fine), do: :send
  defp verdict(:unsure), do: :ask
  defp verdict(says) when says in [:breaks, :declined], do: :block
  defp verdict(:danger), do: :alert
  defp verdict(:nothing), do: :later
end
