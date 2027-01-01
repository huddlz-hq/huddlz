defmodule BrowserHalfWidthWindowSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import Huddlz.Test.BrowserHelpers
  import PhoenixTest

  @title "Saint Augustine Cowork and Coffee on the Plaza"

  step "I run a group with an upcoming huddl that has a long name and address", context do
    owner = generate(user(role: :user))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))

    huddl =
      generate(
        huddl(
          title: @title,
          physical_location: "The Coffee House, San Marco Avenue, St. Augustine, FL, USA",
          group_id: group.id,
          creator_id: owner.id,
          actor: owner
        )
      )

    Map.merge(context, %{conn: sign_in(context.conn, owner), group: group, huddl: huddl})
  end

  step "I open the group's huddlz in a browser", context do
    open_list(context, "/organize/#{context.group.slug}/huddlz", "#organize-huddl-")
  end

  step "I open my agenda in a browser", context do
    open_list(context, "/agenda", "#calendar-entry-")
  end

  step "the huddl can be read, with nothing covering it or cut off", context do
    conn =
      assert_browser(context.conn, """
      (() => {
        const row = document.querySelector(#{inspect(context.row)});
        const box = row.getBoundingClientRect();
        const list = row.closest('[data-live-list][id]').getBoundingClientRect();
        const words = [];
        const walker = document.createTreeWalker(row, NodeFilter.SHOW_TEXT);
        while (walker.nextNode()) {
          if (!walker.currentNode.data.trim()) continue;
          const range = document.createRange();
          range.selectNodeContents(walker.currentNode);
          words.push({text: walker.currentNode.data.trim(), lines: [...range.getClientRects()]});
        }
        const title = words.find(({text}) => text === #{inspect(@title)});
        const inside = (line) => line.left >= box.left && line.right <= Math.min(box.right, list.right);
        const covers = (a, b) =>
          Math.min(a.right, b.right) - Math.max(a.left, b.left) > 1 &&
          Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top) > 4;
        return title.lines.length <= 2 &&
          words.every(({lines}) => lines.every(inside)) &&
          words.every((a, i) => words.slice(i + 1).every((b) =>
            !a.lines.some((x) => b.lines.some((y) => covers(x, y)))));
      })()
      """)

    Map.put(context, :conn, conn)
  end

  defp open_list(context, path, prefix) do
    row = prefix <> context.huddl.id

    conn =
      context.conn
      |> visit(path)
      |> assert_has(".phx-connected")
      |> assert_has(row, text: @title)

    Map.merge(context, %{conn: conn, row: row})
  end
end
