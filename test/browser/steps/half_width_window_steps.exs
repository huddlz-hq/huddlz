defmodule BrowserHalfWidthWindowSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Huddlz.Generator
  import Huddlz.Test.BrowserHelpers
  import PhoenixTest

  @title "Saint Augustine Cowork and Coffee on the Plaza"
  @address "The Coffee House, San Marco Avenue, St. Augustine, FL, USA"

  step "I run a group with an upcoming huddl that has a long name and address", context do
    owner = generate(user(role: :user))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    location = generate(group_location(group_id: group.id, address: @address, actor: owner))

    huddl =
      generate(
        huddl(
          title: @title,
          group_location_id: location.id,
          group_id: group.id,
          creator_id: owner.id,
          actor: owner
        )
      )

    Map.merge(context, %{conn: sign_in(context.conn, owner), group: group, huddl: huddl})
  end

  step "I open the group's huddlz in a browser", context do
    open_page(
      context,
      "/organize/#{context.group.slug}/huddlz",
      "#organize-huddl-#{context.huddl.id}"
    )
  end

  step "I open my agenda in a browser", context do
    open_page(context, "/agenda", "#calendar-entry-#{context.huddl.id}")
  end

  # Only the dot of the huddl's link is visible, so the link itself can't be asked for.
  step "I open the month of the huddl in a browser", context do
    day = local_day(context.huddl)

    open_page(
      context,
      "/calendar/month?month=#{Calendar.strftime(day, "%Y-%m")}",
      "#calendar-day-link-#{day}"
    )
  end

  # In full: on a line or two, not shortened, inside the row, and with no other
  # words of the row over them.
  step "the huddl's name and address can be read in full", context do
    conn =
      context.conn
      |> assert_has(context.row, text: @title)
      |> assert_has(context.row, text: @address)
      |> assert_browser("""
      (() => {
        const row = document.querySelector(#{inspect(context.row)});
        const box = row.getBoundingClientRect();
        const words = [];
        const walker = document.createTreeWalker(row, NodeFilter.SHOW_TEXT);
        while (walker.nextNode()) {
          const text = walker.currentNode.data.trim();
          if (!text) continue;
          const range = document.createRange();
          range.selectNodeContents(walker.currentNode);
          words.push({text, element: walker.currentNode.parentElement, lines: [...range.getClientRects()]});
        }
        const covers = (a, b) =>
          Math.min(a.right, b.right) - Math.max(a.left, b.left) > 1 &&
          Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top) > 4;
        return [#{inspect(@title)}, #{inspect(@address)}].every((text) => {
          const found = words.find((word) => word.text === text);
          return found.lines.length <= 2 &&
            found.element.scrollWidth <= found.element.clientWidth + 1 &&
            found.lines.every((line) => line.left >= box.left && line.right <= box.right) &&
            !words.some((word) => word !== found &&
              word.lines.some((a) => found.lines.some((b) => covers(a, b))));
        });
      })()
      """)

    Map.put(context, :conn, conn)
  end

  step "its Edit and Copy buttons are within reach", context do
    conn =
      assert_browser(context.conn, """
      ['Edit', 'Copy'].every((label) => {
        const button = [...document.querySelectorAll(#{inspect(context.row <> " a")})]
          .find((link) => link.textContent.trim() === label);
        const {left, right, top, bottom} = button.getBoundingClientRect();
        return [left + 8, right - 8].every((x) =>
          button.contains(document.elementFromPoint(x, (top + bottom) / 2)));
      })
      """)

    Map.put(context, :conn, conn)
  end

  # A real click where the dot is, which may land on the day around it.
  step "I click the huddl's dot", context do
    {:ok, %{"x" => x, "y" => y}} =
      PlaywrightEx.Frame.evaluate(context.conn.frame_id,
        expression: """
        (() => {
          const dot = document.querySelector('#month-calendar #calendar-entry-#{context.huddl.id}');
          dot.scrollIntoView({block: 'center'});
          const {left, top, width, height} = dot.getBoundingClientRect();
          return {x: left + width / 2, y: top + height / 2};
        })()
        """,
        timeout: 5_000
      )

    page = context.conn.page_id
    {:ok, _} = PlaywrightEx.Page.mouse_move(page, x: x, y: y, timeout: 5_000)
    {:ok, _} = PlaywrightEx.Page.mouse_down(page, timeout: 5_000)
    {:ok, _} = PlaywrightEx.Page.mouse_up(page, timeout: 5_000)
    context
  end

  step "its day opens and lists the huddl", context do
    conn =
      context.conn
      |> assert_has("#calendar-day-panel h2",
        text: Calendar.strftime(local_day(context.huddl), "%B %-d")
      )
      |> assert_has("#calendar-day-entry-#{context.huddl.id}", text: @title)

    Map.put(context, :conn, conn)
  end

  defp open_page(context, path, row) do
    conn =
      context.conn
      |> visit(path)
      |> assert_has(".phx-connected")
      |> assert_has(row)

    Map.merge(context, %{conn: conn, row: row})
  end

  defp local_day(huddl) do
    huddl.starts_at |> DateTime.shift_zone!("America/New_York") |> DateTime.to_date()
  end
end
