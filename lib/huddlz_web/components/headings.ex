defmodule HuddlzWeb.Components.Headings do
  @moduledoc """
  The heading a page opens with, and the heading of a panel.

  ```
  <.page_head title="Members">
    12 people · Public group
    <:actions>
      <.button navigate={~p"/groups/new"}>Edit group</.button>
    </:actions>
  </.page_head>

  <.panel_head title="Visibility" sub="Choose who can find this group." />
  ```
  """
  use Phoenix.Component

  attr :title, :string, required: true
  attr :class, :any, default: nil

  slot :inner_block, doc: "the line under the title"
  slot :actions

  def page_head(assigns) do
    ~H"""
    <div class={["page-head", @class]}>
      <div>
        <h1>{@title}</h1>
        <p :if={@inner_block != []}>{render_slot(@inner_block)}</p>
      </div>
      <div :if={@actions != []} class="actions">{render_slot(@actions)}</div>
    </div>
    """
  end

  attr :title, :string, required: true
  attr :id, :string, default: nil, doc: "names the heading, for a region it labels"
  attr :sub, :string, default: nil
  attr :class, :any, default: nil

  slot :inner_block, doc: "what sits at the far end of the heading"

  def panel_head(assigns) do
    ~H"""
    <div class={["panel-head", @class]}>
      <div>
        <h2 id={@id}>{@title}</h2>
        <div :if={@sub} class="panel-sub">{@sub}</div>
      </div>
      {render_slot(@inner_block)}
    </div>
    """
  end

  attr :periods, :list, required: true, doc: "`{key, label}` for each choice"
  attr :period, :string, required: true
  attr :path, :any, required: true, doc: "the page's path for a period's key"

  @doc "Picks the period an overview's figures cover."
  def period_tabs(assigns) do
    ~H"""
    <nav id="overview-period" class="cal-view-tabs" aria-label="Period">
      <.link
        :for={{key, label} <- @periods}
        patch={@path.(key)}
        class={["scope-tab", key == @period && "is-active"]}
        aria-current={if key == @period, do: "page"}
      >
        {label}
      </.link>
    </nav>
    """
  end
end
