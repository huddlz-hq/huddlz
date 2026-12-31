defmodule HuddlzWeb.Components.PersonMark do
  @moduledoc """
  The app's mark for a person: their picture, or initials on a color that
  stays the same for them wherever they appear. People are round; groups are
  rounded squares.
  """
  use Phoenix.Component

  attr :user, :map, required: true

  def person_mark(assigns) do
    assigns =
      assigns
      |> assign(:picture, HuddlzWeb.Avatar.picture_url(assigns.user))
      |> assign(:initials, HuddlzWeb.Avatar.initials(assigns.user) || "?")
      |> assign(:variant, mark_variant(assigns.user.id))

    ~H"""
    <div class={["member-mark", @variant]} title={@user.display_name}>
      <img :if={@picture} src={@picture} alt={@user.display_name || ""} />
      <%= if is_nil(@picture) do %>
        {@initials}
      <% end %>
    </div>
    """
  end

  @doc "The color a person keeps wherever they appear."
  def mark_variant(user_id), do: "m#{:erlang.phash2(user_id, 5) + 1}"
end
