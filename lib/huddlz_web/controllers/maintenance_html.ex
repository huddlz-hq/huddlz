defmodule HuddlzWeb.MaintenanceHTML do
  @moduledoc """
  The page everyone sees while `HuddlzWeb.Plugs.Maintenance` is on.

  The landing page's crowd passes boxes down a line. The styles are in the page,
  so it needs nothing else from the app.
  """
  use HuddlzWeb, :html

  embed_templates "maintenance_html/*"

  # Coat, skin, hair and trousers, in the landing page's colors.
  @people [
    {"#2747d9", "#f3c7a6", "#3a2417", "#1f2f5c"},
    {"#ff4b3e", "#8a5636", "#1d1310", "#3d3d46"},
    {"#fff4dc", "#e3a878", "#6b3d1f", "#2747d9"},
    {"#0f7a52", "#5b3622", "#1d1310", "#efe6d4"},
    {"#ff7ab8", "#f3c7a6", "#c9772f", "#2c2170"},
    {"#18cbd4", "#c98a5a", "#1d1310", "#5a1050"},
    {"#7b45d6", "#8a5636", "#3a2417", "#1f2f5c"},
    {"#ff8a1f", "#e3a878", "#d8d0c4", "#3d3d46"}
  ]

  # The line runs past both edges, so boxes come in and leave out of sight.
  defp line do
    @people
    |> Stream.cycle()
    |> Stream.with_index()
    |> Enum.take(17)
    |> Enum.map(fn {{coat, skin, hair, legs}, i} ->
      %{x: i * 100 - 80, coat: coat, skin: skin, hair: hair, legs: legs, bun?: rem(i, 3) == 1}
    end)
  end
end
