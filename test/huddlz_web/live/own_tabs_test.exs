defmodule HuddlzWeb.OwnTabsTest do
  use HuddlzWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  test "the appearance chosen in one tab reaches the others", %{conn: conn} do
    user = generate(user())
    {:ok, view, _html} = conn |> login(user) |> live(~p"/agenda")

    user
    |> Ash.Changeset.for_update(:update_theme_preference, %{theme_preference: :dark}, actor: user)
    |> Ash.update!()

    assert_push_event(view, "theme", %{theme: "dark"})
  end
end
