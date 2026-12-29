defmodule Huddlz.Prototype.RulesCheck do
  @moduledoc """
  PROTOTYPE. Reads words before anyone else does.

  A quick reader sees everything. Only what it says clearly breaks the rules
  goes to a careful reader, and nothing is blocked unless both agree.

  The answer is one of:

    * `:send`  - it goes out
    * `:ask`   - it could be read badly, so the writer decides
    * `:block` - it clearly breaks the rules; the writer changes the words
    * `:alert` - a threat or a risk to a child; staff are told at once
    * `:later` - the readers could not be reached
  """

  alias Huddlz.Prototype.{ClaudeReader, StandInReader}

  def reader, do: if(ClaudeReader.on?(), do: ClaudeReader, else: StandInReader)

  @doc "`place` is where the words go: :update, :note, :question, :answer, :chat, :group or :huddl."
  def run(text, place, on_second_look \\ fn -> :ok end) do
    reader = reader()

    case reader.quick(text, place) do
      %{says: :fine} = first ->
        answer(:send, [first])

      %{says: :unsure} = first ->
        answer(:ask, [first])

      %{says: :error} = first ->
        answer(:later, [first])

      first ->
        on_second_look.()
        second = reader.careful(text, place)
        answer(agreed(second), [first, second])
    end
  end

  defp agreed(%{says: :danger}), do: :alert
  defp agreed(%{says: :breaks}), do: :block
  defp agreed(%{says: :unsure}), do: :ask
  defp agreed(%{says: :error}), do: :later
  defp agreed(%{says: :fine}), do: :send

  defp answer(verdict, opinions) do
    last = List.last(opinions)
    %{verdict: verdict, rule: last[:rule], quote: last[:quote], opinions: opinions}
  end
end
