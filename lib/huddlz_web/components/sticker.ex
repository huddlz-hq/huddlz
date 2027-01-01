defmodule HuddlzWeb.Components.Sticker do
  @moduledoc """
  Draws a sticker: a die-cut picture with a white edge, or only its grey shape
  while it is still to be earned. The pictures are in `sticker/`, one file each.

  Not every rung of a ladder has a picture of its own. One that doesn't wears
  the picture of the rung below it with its number on a label, so a ladder can
  go on forever. The yearly ones wear their year the same way.
  """
  use Phoenix.Component

  embed_templates "sticker/*"

  # The rungs with a picture, highest first.
  @pictures %{
    class: [{1, :class_of}],
    years: [{1, :lap}],
    huddlz: [
      {1000, :statue_pending},
      {500, :holding_up_the_roof},
      {250, :local_celebrity},
      {100, :basically_furniture},
      {50, :me_again},
      {25, :social_butterfly},
      {10, :touched_grass},
      {5, :has_plans},
      {1, :left_the_house}
    ],
    huddlz_in_year: [
      {300, :never_home},
      {200, :lives_out_of_a_bag},
      {100, :booked_solid},
      {52, :once_a_week},
      {12, :once_a_month}
    ],
    groups: [{10, :octopus}, {3, :group_chat_problem}, {1, :one_of_us}],
    started: [{1, :started_something}],
    organized: [
      {100, :mayor},
      {25, :has_the_keys},
      {10, :herds_cats},
      {1, :ordered_the_pizza}
    ],
    full_house: [{1, :full_house}],
    one_day: [{3, :hat_trick}, {2, :double_feature}],
    one_group: [{10, :the_usual}],
    first_in: [{1, :first}],
    off_the_bench: [{1, :off_the_bench}],
    places: [{5, :tourist}],
    online: [{5, :pajama_bottoms}]
  }

  attr :sticker, :map, required: true, doc: "its measure, number and year"
  attr :locked, :boolean, default: false

  def sticker(%{sticker: %{measure: measure, number: number, year: year}} = assigns) do
    {rung, picture} = Enum.find(@pictures[measure], fn {rung, _picture} -> rung <= number end)

    label =
      cond do
        measure == :huddlz_in_year -> Integer.to_string(year)
        rung != number -> short(number)
        true -> nil
      end

    assigns = assign(assigns, label: label, number: number, year: year, picture: picture)

    ~H"""
    <svg class="sticker" viewBox="-10 -10 140 142" aria-hidden="true">
      {apply(__MODULE__, @picture, [assigns])}
    </svg>
    """
  end

  @doc "The sticker nobody has told them about."
  def mystery_sticker(assigns) do
    assigns = assign(assigns, label: nil, locked: false)

    ~H"""
    <svg class="sticker" viewBox="-10 -10 140 142" aria-hidden="true">{surprise(assigns)}</svg>
    """
  end

  # 1,500 is "1.5K" on a label.
  defp short(number) when number < 1000, do: Integer.to_string(number)
  defp short(number) when rem(number, 1000) == 0, do: "#{div(number, 1000)}K"
  defp short(number), do: "#{Float.round(number / 1000, 1)}K"

  attr :locked, :boolean, required: true
  attr :label, :string, required: true
  slot :outline, required: true, doc: "the shape it is cut to"
  slot :inner_block, required: true

  defp cut_out(assigns) do
    assigns =
      assign(assigns, :width, assigns.label && max(34, 12 + 13 * String.length(assigns.label)))

    ~H"""
    <g :if={!@locked} class="sticker-shadow" transform="translate(2 5)">
      {render_slot(@outline)}<.label_shape :if={@label} width={@width} />
    </g>
    <g class={if @locked, do: "sticker-hole", else: "sticker-edge"}>
      {render_slot(@outline)}<.label_shape :if={@label} width={@width} />
    </g>
    <%= if !@locked do %>
      {render_slot(@inner_block)}
      <g :if={@label} class="sticker-label">
        <.label_shape width={@width} />
        <text x={120 - @width / 2} y="105" font-size="19" fill="#ffffff">{@label}</text>
      </g>
    <% end %>
    """
  end

  # The pictures worn by the most rungs come in different colors, so they don't
  # all look the same in a long row.
  defp sky(years),
    do: Enum.at(~w(#2c2170 #1c35ad #0f766e #a3265f #7b45d6 #1b1503), rem(years - 1, 6))

  defp stone(huddlz) do
    Enum.at(
      [
        %{light: "#c6ccd4", mid: "#aab0ba", dark: "#7d818c"},
        %{light: "#e5ab73", mid: "#c5874d", dark: "#8a5a30"},
        %{light: "#9fe0c5", mid: "#6fc2a2", dark: "#3c8a6e"},
        %{light: "#ffc4dc", mid: "#f59ac0", dark: "#c4628e"},
        %{light: "#a9bcff", mid: "#7a91f2", dark: "#3f55c0"},
        %{light: "#ffe27a", mid: "#f5c12e", dark: "#b9860c"}
      ],
      rem(div(huddlz, 500) - 2, 6)
    )
  end

  attr :width, :integer, required: true

  defp label_shape(assigns) do
    ~H"""
    <rect x={120 - @width} y="82" width={@width} height="32" rx="16" />
    """
  end

  attr :x, :any, required: true
  attr :y, :any, required: true
  attr :size, :any, default: 1
  attr :color, :string, default: "#1b1503"

  defp face(assigns) do
    ~H"""
    <g transform={"translate(#{@x} #{@y}) scale(#{@size})"}>
      <circle cx="-11" r="3" fill={@color} />
      <circle cx="11" r="3" fill={@color} />
      <path d="M-6 6q6 7 12 0" fill="none" stroke={@color} stroke-width="3.4" stroke-linecap="round" />
    </g>
    """
  end

  attr :x, :any, required: true
  attr :y, :any, required: true
  attr :size, :any, default: 1

  defp shades(assigns) do
    ~H"""
    <g transform={"translate(#{@x} #{@y}) scale(#{@size})"}>
      <path
        d="M-22-6H22V-2C22 6 17 9 11 9S2 5 1-1H-1C-2 5-5 9-11 9S-22 6-22-2Z"
        fill="#1b1503"
      />
      <path d="M-17-2h5M6-2h5" stroke="#ffffff" stroke-width="2.4" stroke-linecap="round" />
    </g>
    """
  end

  attr :x, :any, required: true
  attr :y, :any, required: true
  attr :coat, :string, required: true
  attr :skin, :string, required: true
  attr :hair, :string, required: true

  defp person(assigns) do
    ~H"""
    <g transform={"translate(#{@x} #{@y})"}>
      <path d="M-15 50V26a15 15 0 0130 0v24Z" fill={@coat} />
      <circle r="12.5" fill={@skin} />
      <path d="M-13 1A13 13 0 0113 1Q6-7-2-6-9-5-13 1Z" fill={@hair} />
      <.face x={0} y={2} size={0.42} />
    </g>
    """
  end
end
