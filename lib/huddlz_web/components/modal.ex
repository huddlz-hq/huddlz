defmodule HuddlzWeb.Components.Modal do
  @moduledoc """
  Centered modal dialog with backdrop. `show_modal/2` and `hide_modal/2` are
  the JS commands callers can pipe to patch the open/closed state. The
  outer `data-cc-modal` attribute is what the sidebar-aware modal-shift
  rule in `app.css` hooks onto so the dialog visually centers within the
  main content area (not the full viewport).
  """
  use Phoenix.Component
  use Gettext, backend: HuddlzWeb.Gettext

  import HuddlzWeb.Components.Button, only: [button: 1]

  alias HuddlzWeb.Components.Flash
  alias HuddlzWeb.Components.Icon
  alias Phoenix.LiveView.JS

  attr :id, :string, required: true
  attr :show, :boolean, default: false
  attr :on_cancel, JS, default: %JS{}
  attr :dismiss_on_cancel, :boolean, default: true
  attr :class, :string, default: "w-full max-w-xl"
  attr :return_focus, :string, default: nil
  slot :inner_block, required: true

  def modal(assigns) do
    ~H"""
    <div
      id={@id}
      data-cc-modal
      phx-mounted={@show && show_modal(@id)}
      phx-remove={
        if @return_focus, do: hide_modal(@id) |> JS.focus(to: @return_focus), else: hide_modal(@id)
      }
      data-cancel={if @dismiss_on_cancel, do: JS.exec(@on_cancel, "phx-remove"), else: @on_cancel}
      class="relative z-50 hidden"
    >
      <div
        id={"#{@id}-bg"}
        class="modal-backdrop transition-opacity"
        aria-hidden="true"
      />
      <div
        class="modal-layer"
        aria-labelledby={"#{@id}-title"}
        role="dialog"
        aria-modal="true"
        tabindex="0"
      >
        <div class="modal-center">
          <div class={@class}>
            <.focus_wrap
              id={"#{@id}-container"}
              phx-window-keydown={JS.exec("data-cancel", to: "##{@id}")}
              phx-key="escape"
              phx-click-away={JS.exec("data-cancel", to: "##{@id}")}
              class="modal-panel"
            >
              {render_slot(@inner_block)}
              <button
                phx-click={JS.exec("data-cancel", to: "##{@id}")}
                type="button"
                class="modal-close"
                aria-label={gettext("close")}
              >
                <Icon.icon name="hero-x-mark" class="h-5 w-5" />
              </button>
            </.focus_wrap>
          </div>
        </div>
      </div>
    </div>
    """
  end

  @doc """
  Asks before something is removed or ended. The body says what will happen,
  and the global attributes go to the button that does it. Without a
  `confirm_label` the dialog has no buttons and `:details` brings its own.
  """
  attr :id, :string, required: true
  attr :icon, :string, default: "hero-exclamation-triangle"
  attr :icon_class, :string, default: "h-6 w-6"
  attr :eyebrow, :string, default: nil
  attr :title, :string, required: true
  attr :on_cancel, :string, required: true, doc: "the event that closes the dialog"
  attr :cancel_id, :string, default: nil
  attr :cancel_label, :string, default: nil
  attr :confirm_id, :string, default: nil
  attr :confirm_label, :string, default: nil
  attr :return_focus, :string, default: nil
  attr :rest, :global, include: ~w(disabled)
  slot :inner_block, required: true
  slot :details, doc: "what comes between the body and the buttons"

  def confirm_dialog(assigns) do
    ~H"""
    <.modal id={@id} show on_cancel={JS.push(@on_cancel)} return_focus={@return_focus}>
      <div class="delete-confirm">
        <div class="delete-confirm-icon" aria-hidden="true">
          <Icon.icon name={@icon} class={@icon_class} />
        </div>

        <div class="delete-confirm-copy">
          <span :if={@eyebrow} class="eyebrow eyebrow-magenta">{@eyebrow}</span>
          <h2 id={"#{@id}-title"}>{@title}</h2>
          {render_slot(@inner_block)}
        </div>
      </div>

      {render_slot(@details)}

      <div :if={@confirm_label} class="delete-confirm-actions">
        <.button variant={:muted} id={@cancel_id} phx-click={@on_cancel}>{@cancel_label}</.button>
        <.button variant={:destructive} class="delete-confirm-submit" id={@confirm_id} {@rest}>
          {@confirm_label}
        </.button>
      </div>
    </.modal>
    """
  end

  def show_modal(js \\ %JS{}, id) when is_binary(id) do
    js
    |> JS.show(to: "##{id}")
    |> JS.show(
      to: "##{id}-bg",
      time: 300,
      transition: {"transition-all ease-out duration-300", "opacity-0", "opacity-100"}
    )
    |> Flash.show("##{id}-container")
    |> JS.add_class("overflow-hidden", to: "body")
    |> JS.focus_first(to: "##{id}-container")
  end

  def hide_modal(js \\ %JS{}, id) do
    js
    |> JS.hide(
      to: "##{id}-bg",
      time: 200,
      transition: {"transition-all ease-in duration-200", "opacity-100", "opacity-0"}
    )
    |> Flash.hide("##{id}-container")
    |> JS.hide(to: "##{id}", transition: {"block", "block", "hidden"})
    |> JS.remove_class("overflow-hidden", to: "body")
    |> JS.pop_focus()
  end
end
