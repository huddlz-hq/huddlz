defmodule Huddlz.Accounts.Stickers.Ladder do
  @moduledoc """
  How many of a thing it takes to earn each of its stickers.

  The first rungs are close together, so everyone gets somewhere, and each
  ladder that can keep growing goes on forever at an even step. Someone out
  every night for twenty years never reaches the top of one. The yearly ladder
  ends, and starts over every January.
  """

  # {the first rungs, the step after them}
  @ladders %{
    class: {[1], nil},
    years: {[1], 1},
    huddlz: {[1, 5, 10, 25, 50, 100, 250, 500, 1000], 500},
    huddlz_in_year: {[12, 52, 100, 200, 300], nil},
    groups: {[1, 3, 10, 25], 25},
    started: {[1, 3, 10], 10},
    organized: {[1, 10, 25, 50, 100, 250, 500], 500},
    full_house: {[1, 10, 25, 50, 100], 100},
    one_day: {[2, 3, 4, 5], nil},
    one_group: {[10, 50, 100, 250, 500], 500},
    first_in: {[1, 10, 50, 100, 250], 250},
    off_the_bench: {[1, 10, 50, 100], 100},
    places: {[5, 10, 25, 50, 100], 100},
    online: {[5, 25, 100, 250], 250}
  }

  def measures, do: Map.keys(@ladders)

  @doc "The numbers that earn a sticker, lowest first. Endless for most measures."
  @spec rungs(atom()) :: Enumerable.t()
  def rungs(measure) do
    case Map.fetch!(@ladders, measure) do
      {first, nil} -> first
      {first, step} -> Stream.concat(first, Stream.iterate(List.last(first) + step, &(&1 + step)))
    end
  end
end
