defmodule HuddlzWeb.OutsideLiveTest do
  @moduledoc "What the model is told, which no page shows as text."
  use HuddlzWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  setup do
    owner = generate(user())
    %{owner: owner, group: generate(group(is_public: true, actor: owner))}
  end

  defp meet(%{owner: owner, group: group}, opts) do
    [group_id: group.id, creator_id: owner.id, latitude: 29.91994, longitude: -81.32391]
    |> Keyword.merge(opts)
    |> past_huddl()
    |> generate()
  end

  defp model(conn) do
    {:ok, view, _html} = live(conn, ~p"/outside")
    render_hook(view, "open")
    assert_reply(view, reply)
    reply
  end

  test "a huddl is as long as the clock on the wall says", %{conn: conn} = context do
    # The clocks went forward at 2 am that night.
    meet(context, starts_at: ~U[2026-03-08 06:32:00Z], ends_at: ~U[2026-03-08 08:32:00Z])

    %{huddlz: [huddl]} = model(conn)

    assert %{day: ~D[2026-03-08], hours: 3.0} = huddl
    assert_in_delta huddl.hour, 1 + 32 / 60, 0.001
  end

  test "the model knows which neighborhood each map is of", %{conn: conn} do
    %{places: places} = model(conn)
    assert "st-augustine" in Enum.map(places, & &1.file)
  end

  # A page that reconnects has to let go of what it may no longer show.
  test "changed huddlz make it another model", %{conn: conn} = context do
    huddl = meet(context, title: "Morning Cowork")
    before = world_id(conn)
    assert world_id(conn) == before

    Ash.Seed.update!(huddl, %{is_private: true})
    assert world_id(conn) != before
  end

  defp world_id(conn) do
    {:ok, view, _html} = live(conn, ~p"/outside")

    [id] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query(".outside-world")
      |> LazyHTML.attribute("id")

    id
  end
end
