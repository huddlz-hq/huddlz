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
    * `:later` - the readers can't be reached, or not in time, so nobody knows yet

  `mix huddlz.rules_check` tries the readers on the examples in
  `test/support/rules_check_examples.md`. Run it after changing a model or the
  instructions.
  """

  alias Huddlz.RulesCheck.{Instructions, Reader}

  @longest :timer.seconds(30)

  @type verdict :: :send | :ask | :block | :alert | :later
  @type t :: %{
          verdict: verdict(),
          rule: String.t() | nil,
          quote: String.t() | nil,
          readings: [Reader.reading()]
        }

  @doc """
  Checks `text`, written at `place`.

  It takes `longest/0` at most. Without an answer by then the verdict is `:later`.

  `:rule` finishes the sentence "This looks like ...", and `:quote` is the part
  of the text that shows it. Either can be `nil`, whatever the verdict: a reader
  can object without naming a rule, and one that declines never does.

  Options:

    * `:still_allowed?` - asked before each time the text leaves huddlz. Once it says
      no, the text goes nowhere else and the verdict is `:later`.
    * `:within` - how many milliseconds to give it instead
  """
  @spec check(String.t(), Instructions.place(), keyword()) :: t()
  def check(text, place, opts \\ []) when is_binary(text) and is_atom(place) do
    still_allowed? = Keyword.get(opts, :still_allowed?, fn -> true end)
    within = Keyword.get(opts, :within, @longest)
    reading = Task.async(fn -> attempt(fn -> read(text, place, still_allowed?) end) end)

    case Task.yield(reading, within) || Task.shutdown(reading, :brutal_kill) do
      {:ok, {:done, found}} -> found
      {:ok, {:failed, kind, reason, trace}} -> :erlang.raise(kind, reason, trace)
      {:exit, reason} -> exit(reason)
      nil -> %{verdict: :later, rule: nil, quote: nil, readings: []}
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

  defp read(text, place, still_allowed?) do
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
