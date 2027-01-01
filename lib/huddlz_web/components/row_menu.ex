defmodule HuddlzWeb.Components.RowMenu do
  @moduledoc """
  One quiet menu at the end of a row, holding exactly what the viewer may do
  with it. A native popover: the trigger's `popovertarget` opens it, each
  item's `popovertargetaction="hide"` closes it on pick, the browser handles
  Escape, click-away and focus return, and the PopoverMenu hook places it
  beside its trigger.
  """
  use Phoenix.Component

  import HuddlzWeb.Components.Icon

  attr :id, :string, required: true
  attr :name, :string, required: true, doc: "who the menu is about"
  attr :class, :any, default: nil
  slot :inner_block, required: true

  @doc "A ⋯ trigger and the menu behind it."
  def row_menu(assigns) do
    ~H"""
    <div class={["member-menu", @class]}>
      <button
        type="button"
        id={"#{@id}-trigger"}
        class="icon-pill member-menu-trigger"
        popovertarget={@id}
        aria-label={"Options for #{@name}"}
        aria-haspopup="menu"
      >
        <.icon name="hero-ellipsis-horizontal" class="size-4" />
      </button>
      <.row_menu_popover id={@id} name={@name}>{render_slot(@inner_block)}</.row_menu_popover>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :name, :string, required: true
  slot :inner_block, required: true

  @doc "The menu alone, for a caller that supplies its own trigger."
  def row_menu_popover(assigns) do
    ~H"""
    <div
      id={@id}
      class="row-menu"
      popover="auto"
      role="menu"
      aria-label={"Options for #{@name}"}
      phx-hook="PopoverMenu"
    >
      {render_slot(@inner_block)}
    </div>
    """
  end

  attr :menu, :string, required: true, doc: "the id of the menu the item closes"
  attr :icon, :string, required: true
  attr :danger, :boolean, default: false
  attr :rest, :global
  slot :inner_block, required: true

  def row_menu_item(assigns) do
    ~H"""
    <button
      type="button"
      class={["row-menu-item", @danger && "is-danger"]}
      role="menuitem"
      popovertarget={@menu}
      popovertargetaction="hide"
      {@rest}
    >
      <.icon name={@icon} class="size-4 row-menu-icon" /> {render_slot(@inner_block)}
    </button>
    """
  end
end
