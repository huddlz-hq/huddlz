defmodule HuddlzWeb.Components.House do
  @moduledoc """
  The house a group gets in the Neighborhood watch. Its shape and colors come
  from the group's id, so a group always lives in the same one.

  The drawing only backs up the words beside it, so it is hidden from screen
  readers.
  """
  use Phoenix.Component

  import HuddlzWeb.Components.Card, only: [group_initials: 1]

  @shapes [:gable, :shop, :tall, :barn, :cottage, :cabin]

  # Walls, roof and trim.
  @paints [
    {"#3a5af0", "#1a2a86", "#ffffff"},
    {"#ff4b3e", "#8f1710", "#ffffff"},
    {"#0f8f60", "#06412b", "#ffffff"},
    {"#ff8a1f", "#7d3200", "#ffffff"},
    {"#ff7ab8", "#961c58", "#ffffff"},
    {"#9a66f5", "#43208f", "#ffffff"},
    {"#fffaf0", "#1f5fbf", "#ffd21f"}
  ]

  # Where people stand out front, and what they wear.
  @people [
    {60, 312, "#ffd21f", "#8a5636"},
    {150, 314, "#2747d9", "#f3c7a6"},
    {84, 320, "#ffffff", "#c98a5a"},
    {172, 322, "#2bab70", "#5b3622"},
    {44, 324, "#ff8a1f", "#e3a878"},
    {108, 326, "#7b45d6", "#8a5636"},
    {134, 330, "#ff4b3e", "#f3c7a6"},
    {70, 334, "#18cbd4", "#5b3622"}
  ]

  attr :group, :map, required: true
  attr :lit?, :boolean, default: false, doc: "whether the lights are on"

  attr :people, :integer,
    default: 0,
    doc: "how many people are going, for a house that is meeting"

  attr :you?, :boolean, default: false, doc: "whether the person looking is one of them"
  attr :asleep, :boolean, default: false, doc: "a cat sleeps out front of a group gone quiet"

  def house(assigns) do
    {wall, roof, trim} = pick(assigns.group, @paints)

    assigns =
      assign(assigns,
        paint: "--wall: #{wall}; --roof: #{roof}; --trim: #{trim}",
        shape: pick(assigns.group, @shapes),
        crowd: crowd(assigns)
      )

    ~H"""
    <svg
      class={["house", @lit? && "is-lit"]}
      viewBox="0 0 220 340"
      style={@paint}
      aria-hidden="true"
    >
      <circle :if={@lit?} class="house-glow" cx="106" cy="212" r="92" />
      <.tree />
      <g class="house-body">
        <g :if={@lit?} class="house-smoke" transform="translate(162 62)">
          <circle :for={_puff <- 1..3} r="8" />
        </g>
        <.walls shape={@shape} />
        <g class="house-sign" transform="translate(196 208)">
          <circle r="21" />
          <text y="6">{group_initials(@group.name)}</text>
        </g>
      </g>
      <g :if={@asleep} class="house-cat" transform="translate(66 308)">
        <path d="M-19-8a19 10 0 0 1 38 0 19 9 0 0 1-38 0z" />
        <path d="M-24-11l1-13 6 5h5l6-5v13a9 8 0 0 1-18 0z" />
        <text x="-34" y="-28">z</text>
        <text class="is-big" x="-45" y="-40">z</text>
      </g>
      <g :if={@people > 0} class="house-people">
        <g :for={{x, y, coat, skin} <- @crowd} transform={"translate(#{x} #{y})"}>
          <path d="M-4-14V0M4-14V0" />
          <rect x="-8.5" y="-33" width="17" height="22" rx="7.5" fill={coat} />
          <circle cy="-40" r="7" fill={skin} />
        </g>
        <g :if={@you?} class="house-you" transform="translate(112 338) scale(1.3)">
          <path d="M-4-14V0M4-14V0" />
          <g class="house-wave">
            <path d="m7-27 8-14" />
            <circle cx="16" cy="-43" r="3.5" />
          </g>
          <rect x="-8.5" y="-33" width="17" height="22" rx="7.5" />
          <circle cy="-40" r="7" />
        </g>
      </g>
    </svg>
    """
  end

  attr :sign, :string, default: nil

  @doc "A lot with a fence and no house yet."
  def empty_lot(assigns) do
    ~H"""
    <svg class="house" viewBox="0 0 220 340" aria-hidden="true">
      <.tree />
      <path
        class="house-fence"
        d="M20 300v-34m26 34v-34m26 34v-34m76 34v-34m26 34v-34m26 34v-34M12 276h68M12 290h68M140 276h68M140 290h68"
      />
      <g :if={@sign} class="house-post">
        <path d="M110 300v-90" />
        <rect x="58" y="168" width="104" height="62" rx="12" />
        <text x="110" y="214">{@sign}</text>
      </g>
    </svg>
    """
  end

  # The person looking stands in front, where the sixth would be.
  defp crowd(%{you?: true, people: count}),
    do: @people |> List.delete_at(5) |> Enum.take(count - 1)

  defp crowd(%{people: count}), do: Enum.take(@people, count)

  defp pick(group, choices),
    do: Enum.at(choices, :erlang.phash2({group.id, length(choices)}, length(choices)))

  defp tree(assigns) do
    ~H"""
    <g class="house-tree">
      <path d="M204 300v-60m0 28 11-14m-11 4-10-12" />
      <circle cx="204" cy="232" r="19" />
      <circle cx="194" cy="246" r="12" />
    </g>
    """
  end

  attr :shape, :atom, required: true

  defp walls(%{shape: :gable} = assigns) do
    ~H"""
    <path class="roof" d="M150 128V72h20v56z" />
    <path class="wall" d="M34 138h152v162H34z" />
    <path class="shade" d="M146 138h40v162h-40z" />
    <path class="roof" d="m16 144 94-86 94 86z" />
    <.pane x={97} y={92} w={26} h={26} r={13} />
    <.pane x={54} y={160} w={34} h={38} />
    <.pane x={132} y={160} w={34} h={38} />
    <.pane x={54} y={228} w={46} h={40} />
    <.door x={126} y={226} w={40} h={74} />
    """
  end

  defp walls(%{shape: :shop} = assigns) do
    ~H"""
    <path class="roof" d="M152 124V76h20v48z" />
    <path class="wall" d="M28 124h164v176H28z" />
    <path class="shade" d="M150 124h42v176h-42z" />
    <path class="roof" d="M20 110h180v18H20z" />
    <.pane x={44} y={144} w={30} h={36} />
    <.pane x={95} y={144} w={30} h={36} />
    <.pane x={146} y={144} w={30} h={36} />
    <.pane x={42} y={228} w={82} h={48} />
    <.door x={142} y={226} w={36} h={74} />
    <path class="trim" d="M32 198h156l8 22H24z" />
    <path
      class="roof"
      d="M32 198h19l-4 22H24zm38 0h19l-2 22H66zm38 0h20l1 22h-22zm39 0h19l4 22h-21z"
    />
    """
  end

  defp walls(%{shape: :tall} = assigns) do
    ~H"""
    <path class="roof" d="M152 80V46h18v34z" />
    <path class="wall" d="M56 100h112v200H56z" />
    <path class="shade" d="M138 100h30v200h-30z" />
    <path class="roof" d="m48 104 14-46q50-14 100 0l14 46z" />
    <.pane x={98} y={70} w={26} h={26} r={12} />
    <.pane x={72} y={120} w={30} h={36} />
    <.pane x={122} y={120} w={30} h={36} />
    <.pane x={72} y={178} w={30} h={36} />
    <.pane x={122} y={178} w={30} h={36} />
    <.pane x={72} y={238} w={30} h={34} />
    <.door x={120} y={232} w={34} h={68} />
    """
  end

  defp walls(%{shape: :barn} = assigns) do
    ~H"""
    <path class="roof" d="M152 120V76h18v44z" />
    <path class="wall" d="M34 300V162l16-46 60-40 60 40 16 46v138z" />
    <path class="shade" d="m146 100 24 16 16 46v138h-40z" />
    <path
      class="roof"
      d="m22 164 20-54 68-46 68 46 20 54-13 4-18-50-57-38-57 38-18 50z"
    />
    <.pane x={94} y={112} w={32} h={34} />
    <.pane x={46} y={190} w={28} h={34} />
    <.pane x={146} y={190} w={28} h={34} />
    <.door x={88} y={214} w={46} h={86} />
    """
  end

  defp walls(%{shape: :cottage} = assigns) do
    ~H"""
    <path class="roof" d="M150 130V74h20v56z" />
    <path class="wall" d="M30 188h160v112H30z" />
    <path class="shade" d="M150 188h40v112h-40z" />
    <path class="roof" d="M12 200q22-88 98-96 76 8 98 96-98-18-196 0z" />
    <.pane x={95} y={134} w={30} h={34} r={14} />
    <.pane x={46} y={218} w={36} h={38} r={14} />
    <.pane x={142} y={218} w={34} h={38} r={14} />
    <.door x={94} y={222} w={36} h={78} />
    """
  end

  defp walls(%{shape: :cabin} = assigns) do
    ~H"""
    <path class="roof" d="M152 170V74h20v96z" />
    <path class="wall" d="m110 74 86 226H24z" />
    <path class="shade" d="m110 74 86 226h-54z" />
    <path class="roof" d="m110 44 102 256h-20L110 92 28 300H8z" />
    <.pane x={95} y={142} w={30} h={34} />
    <.pane x={62} y={226} w={34} h={38} />
    <.door x={114} y={220} w={38} h={80} />
    """
  end

  attr :x, :integer, required: true
  attr :y, :integer, required: true
  attr :w, :integer, required: true
  attr :h, :integer, required: true
  attr :r, :integer, default: 3

  defp pane(assigns) do
    ~H"""
    <rect class="trim" x={@x - 3} y={@y - 3} width={@w + 6} height={@h + 6} rx={@r + 2} />
    <rect class="glass" x={@x} y={@y} width={@w} height={@h} rx={@r} />
    <path class="bars" d={"M#{@x + @w / 2} #{@y}v#{@h}M#{@x} #{@y + @h / 2}h#{@w}"} />
    """
  end

  attr :x, :integer, required: true
  attr :y, :integer, required: true
  attr :w, :integer, required: true
  attr :h, :integer, required: true

  defp door(assigns) do
    ~H"""
    <rect class="trim" x={@x - 4} y={@y - 4} width={@w + 8} height={@h + 4} rx="6" />
    <rect class="roof" x={@x} y={@y} width={@w} height={@h} rx="4" />
    <circle class="trim" cx={@x + @w - 7} cy={@y + @h / 2 + 4} r="2.8" />
    """
  end
end
