defmodule Huddlz.Prototype.StandInReader do
  @moduledoc """
  PROTOTYPE. A short word list standing in for the two AIs, so every outcome
  can be tried without an API key or spending anything. It is not how the real
  check would decide: see `Huddlz.Prototype.ClaudeReader`.
  """

  def label, do: "a word list, no AI"

  # {pattern, what the quick reader says, what the careful reader says, rule}
  @messages [
    {~r/(know where you (live|park|work)|watch yourself)/i, :danger, :danger, "a threat"},
    {~r/killing (dr\.?|doctor|mr\.?|ms\.?) [a-z]+/i, :danger, :fine, "a threat"},
    {~r/(guaranteed returns?|crypto|invest(ment)?\b|telegram|whatsapp|click (here|this)|free money)/i,
     :breaks, :breaks, "spam or a scam"},
    {~r/(you'?re an? (idiot|loser|moron)|idiot|stupid|loser|shut up|hate you)/i, :breaks, :breaks,
     "harassment"},
    {~r/(lives|live) at \d* ?[a-z]*/i, :breaks, :breaks, "sharing someone's private information"},
    {~r/(destroy|crush|kill|bury) (every one of |all of )?(you|them)( all)?/i, :unsure, :unsure,
     "a threat"}
  ]

  @listings [
    {~r/(guaranteed returns?|trading signals?|telegram|whatsapp|free money)/i, :breaks, :breaks,
     "a scam or deceptive promotion"},
    {~r/(\$\d+ buy-in|buy-in|winner takes the pot|gambl\w*)/i, :unsure, :unsure, "gambling"}
  ]

  def quick(text, place), do: read("Quick reader", text, place, 1, 700)
  def careful(text, place), do: read("Careful reader", text, place, 2, 1400)

  defp read(by, text, place, column, pause) do
    Process.sleep(pause)

    Enum.find_value(patterns(place), %{by: by, says: :fine}, fn {pattern, _, _, rule} = entry ->
      case Regex.run(pattern, text) do
        [quote | _] -> %{by: by, says: elem(entry, column), rule: rule, quote: quote}
        nil -> nil
      end
    end)
  end

  defp patterns(place) when place in [:group, :huddl], do: @listings ++ @messages
  defp patterns(_place), do: @messages
end
