defmodule BrowserLiveMotionSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import Huddlz.Test.BrowserHelpers
  import PhoenixTest
  import PhoenixTest.Playwright, only: [evaluate: 2]

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl

  require Ash.Query

  # Notes down what moves, because a motion is over before a step could look.
  step "I have a group's page open in a browser", context do
    host = generate(user(role: :user))
    group = generate(group(is_public: true, owner_id: host.id, actor: host))

    conn =
      context.conn
      |> visit("/groups/#{group.slug}")
      |> assert_has("body .phx-connected")
      |> evaluate("""
      window.moved = [];
      const animate = Element.prototype.animate;
      Element.prototype.animate = function (...motion) {
        window.moved.push(this.textContent);
        return animate.apply(this, motion);
      };
      """)

    Map.merge(context, %{conn: conn, host: host, group: group})
  end

  step "{string} moves into the list", %{args: [title]} = context do
    conn = context.conn |> assert_has("h3", text: title) |> assert_moved(title)
    Map.put(context, :conn, conn)
  end

  step "{string} is cancelled", %{args: [title]} = context do
    conn = evaluate(context.conn, "window.moved = []")

    Huddl
    |> Ash.Query.filter(title == ^title)
    |> Ash.read_one!(actor: context.host)
    |> Communities.cancel_huddl!(nil, actor: context.host)

    Map.put(context, :conn, conn)
  end

  step "{string} fades away and leaves nothing behind", %{args: [title]} = context do
    conn = context.conn |> refute_has("h3", text: title) |> assert_moved(title)
    Map.put(context, :conn, conn)
  end

  defp assert_moved(conn, title) do
    assert_browser(conn, "window.moved.some((text) => text.includes(#{Jason.encode!(title)}))")
  end
end
