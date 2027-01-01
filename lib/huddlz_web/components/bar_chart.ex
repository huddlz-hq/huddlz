defmodule HuddlzWeb.Components.BarChart do
  @moduledoc """
  One labeled bar per stretch of time, and optionally a second bar hanging
  below the line on the same scale. Server-rendered, as the app allows no
  vendor scripts.

  A nil is a stretch nobody measured, drawn as a dash and read out as such,
  which is not the same as a measured zero. The last bar is hatched, since
  the stretch it covers is still going.
  """
  use Phoenix.Component

  @tallest 84
  @shortest 5

  attr :id, :string, required: true
  attr :title, :string, required: true, doc: "what the bars count, read out before them"
  attr :labels, :list, required: true
  attr :values, :list, required: true, doc: "one number per label, nil where nothing was measured"
  attr :below, :list, default: nil, doc: "numbers for the bars hanging below the line"
  attr :unit, :string, default: nil, doc: "what a value above the line is called, as in `joined`"
  attr :below_unit, :string, default: nil

  def bar_chart(assigns) do
    below = assigns.below || Enum.map(assigns.labels, fn _label -> nil end)
    highest = Enum.max(Enum.map(assigns.values ++ below, &(&1 || 0)))

    assigns =
      assign(assigns, :bars, Enum.zip([assigns.labels, assigns.values, below]))
      |> assign(:height, &height(&1, highest))

    ~H"""
    <div
      id={@id}
      class={["bars", length(@labels) > 8 && "is-many"]}
      role="img"
      aria-label={"#{@title}. #{Enum.map_join(@bars, " ", &spoken(&1, @unit, @below_unit))}"}
    >
      <div :for={{label, value, below} <- @bars}>
        <span class="bar-up">
          <b class={is_nil(value) && "is-unknown"}>{value || "–"}</b>
          <i style={@height.(value)}></i>
        </span>
        <span :if={@below} class="bar-down">
          <i style={@height.(below)}></i>
          <b :if={below > 0}>{below}</b>
        </span>
        <small>{label}</small>
      </div>
    </div>
    """
  end

  defp height(value, _highest) when value in [nil, 0], do: "height: 0"

  defp height(value, highest),
    do: "height: #{max(@shortest, round(value * @tallest / highest))}px"

  defp spoken({label, nil, _below}, _unit, _below_unit), do: "#{label}: not measured."
  defp spoken({label, value, nil}, _unit, _below_unit), do: "#{label}: #{value}."

  defp spoken({label, value, below}, unit, below_unit),
    do: "#{label}: #{value} #{unit}, #{below} #{below_unit}."
end
