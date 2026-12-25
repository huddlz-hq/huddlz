defmodule HuddlzWeb.Components.Icon do
  @moduledoc """
  Renders a [Heroicon](https://heroicons.com), or one of huddlz's own outline
  icons drawn on a 24x24 grid.
  """
  use Phoenix.Component

  attr :name, :string, required: true
  attr :class, :string, default: "size-4"

  def icon(%{name: "hero-" <> _} = assigns) do
    ~H"""
    <span class={[@name, @class]} />
    """
  end

  @strokes %{
    "bars" => ~s(<path d="M4 7h16M4 12h16M4 17h16" />),
    "bell" =>
      ~s(<path d="M18 8a6 6 0 0 0-12 0c0 7-3 9-3 9h18s-3-2-3-9" /><path d="M13.7 21a2 2 0 0 1-3.4 0" />),
    "calendar" =>
      ~s(<rect x="3" y="5" width="18" height="16" rx="2" /><path d="M16 3v4M8 3v4M3 11h18" />),
    "check" => ~s(<path d="M5 13l4 4L19 7" />),
    "clock" => ~s(<circle cx="12" cy="12" r="9" /><path d="M12 6v6l4 2" />),
    "cross" => ~s(<circle cx="12" cy="12" r="9" /><path d="M15 9l-6 6M9 9l6 6" />),
    "globe" =>
      ~s(<circle cx="12" cy="12" r="10" /><path d="M2 12h20M12 2a15 15 0 0 1 0 20M12 2a15 15 0 0 0 0 20" />),
    "help" =>
      ~s(<circle cx="12" cy="12" r="9" /><path d="M9.5 9a2.5 2.5 0 0 1 5 0c0 1.5-2.5 2-2.5 3.5" /><path d="M12 17h.01" />),
    "lock" =>
      ~s(<rect x="5" y="11" width="14" height="10" rx="2" /><path d="M8 11V7a4 4 0 1 1 8 0v4" />),
    "next" => ~s(<path d="m9 6 6 6-6 6" />),
    "people" =>
      ~s(<path d="M17 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2" /><circle cx="9.5" cy="7" r="4" />),
    "pin" =>
      ~s(<path d="M12 22s7-7.6 7-13a7 7 0 0 0-14 0c0 5.4 7 13 7 13z" /><circle cx="12" cy="9" r="2.5" />),
    "place" =>
      ~s(<path d="M21 10c0 7-9 13-9 13S3 17 3 10a9 9 0 0 1 18 0z" /><circle cx="12" cy="10" r="3" />),
    "place-and-more" =>
      ~s(<path d="M21 10c0 7-9 13-9 13S3 17 3 10a9 9 0 0 1 18 0z" /><circle cx="12" cy="10" r="3" /><path d="m22 22-2-2" />),
    "previous" => ~s(<path d="m15 18-6-6 6-6" />),
    "search" => ~s(<circle cx="11" cy="11" r="7" /><path d="m20 20-3.5-3.5" />),
    "shield" => ~s(<path d="M12 3 4 6v6c0 5 3.5 8.5 8 9 4.5-.5 8-4 8-9V6l-8-3z" />),
    "user" => ~s(<circle cx="12" cy="8" r="4" /><path d="M4 21a8 8 0 0 1 16 0" />),
    "users" =>
      ~s(<circle cx="9" cy="9" r="3" /><circle cx="17" cy="9" r="2.5" /><path d="M3 19a6 6 0 0 1 12 0" /><path d="M14 17a5 5 0 0 1 7 2" />),
    "video" =>
      ~s(<rect x="3" y="6" width="13" height="12" rx="2" /><path d="m16 10 5-3v10l-5-3" />),
    "waiting" => ~s(<circle cx="12" cy="12" r="9" /><path d="M12 7v5l3 2" />),
    "warn" => ~s(<circle cx="12" cy="12" r="9" /><path d="M12 7v6" /><path d="M12 17h.01" />)
  }

  attr :name, :string, required: true, values: Map.keys(@strokes)
  attr :size, :string, default: nil, doc: "width and height; the stylesheet decides when left out"
  attr :stroke, :string, default: "1.8"
  attr :rest, :global

  def stroke_icon(assigns) do
    assigns = assign(assigns, :shape, Phoenix.HTML.raw(@strokes[assigns.name]))

    ~H"""
    <svg
      width={@size}
      height={@size}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      stroke-width={@stroke}
      stroke-linecap="round"
      stroke-linejoin="round"
      {@rest}
    >
      {@shape}
    </svg>
    """
  end
end
