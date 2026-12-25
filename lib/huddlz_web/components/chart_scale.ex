defmodule HuddlzWeb.Components.ChartScale do
  @moduledoc "Round numbers for a chart's axis."

  @doc "The smallest 1, 2, 5 or 10 times a power of ten that is at least `raw`, and never under 1."
  def nice_step(raw) do
    magnitude = :math.pow(10, floor(:math.log10(max(raw, 1))))

    Enum.find_value([1, 2, 5, 10], fn m ->
      step = round(m * magnitude)
      if step >= raw, do: step
    end)
  end

  @doc "The top gridline: the largest value rounded up to something round."
  def ceiling(values) do
    max = values |> Enum.reject(&is_nil/1) |> Enum.max(fn -> 0 end) |> ceil()

    cond do
      max <= 5 -> 5
      max <= 10 -> 10
      max <= 50 -> div(max + 4, 5) * 5
      true -> div(max + 9, 10) * 10
    end
  end
end
