defmodule BrowserDiscoverNewHuddlzSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import Huddlz.Test.BrowserHelpers
  import ExUnit.Assertions
  import PhoenixTest
  import PhoenixTest.Playwright, only: [evaluate: 3]

  step "I am reading far down the list on Discover in a browser", context do
    host = generate(user(role: :user))
    group = generate(group(is_public: true, owner_id: host.id, actor: host))
    for n <- 1..8, do: publish(group, host, "Weekly walk #{n}", n + 2)

    conn =
      context.conn
      |> visit("/discover")
      |> assert_has("body .phx-connected")
      |> assert_has("h3", text: "Weekly walk 8")

    evaluate(conn, "window.scrollTo(0, 600); window.scrollY", &send(self(), {:scrolled_to, &1}))
    assert_received {:scrolled_to, 600}

    Map.merge(context, %{conn: conn, host: host, group: group})
  end

  step "someone publishes a huddl titled {string}", %{args: [title]} = context do
    publish(context.group, context.host, title, 1)
    context
  end

  step "the offer to show it is in view and the page has not moved", context do
    conn =
      context.conn
      |> assert_has("button", text: "Show 1 new huddl")
      |> assert_browser("""
      (() => {
        const offer = [...document.querySelectorAll('button')]
          .find((button) => button.textContent.includes('new huddl'))
          .getBoundingClientRect();
        const header = document.querySelector('.content-topbar').getBoundingClientRect();
        return window.scrollY === 600 && offer.top >= header.bottom &&
          offer.bottom <= window.innerHeight;
      })()
      """)

    Map.put(context, :conn, conn)
  end

  # Clicked from a script, because Playwright would scroll to a button out of view.
  step "I take up the offer", context do
    evaluate(
      context.conn,
      "[...document.querySelectorAll('button')].find((b) => b.textContent.includes('new huddl')).click()",
      fn _ -> :ok end
    )

    context
  end

  step "the list with {string} starts from the top", %{args: [title]} = context do
    conn =
      context.conn
      |> assert_has("h3", text: title)
      |> refute_has("button", text: "new huddl")
      |> assert_browser("""
      document.querySelector('main h1').getBoundingClientRect().top >=
        document.querySelector('.content-topbar').getBoundingClientRect().bottom
      """)

    Map.put(context, :conn, conn)
  end

  defp publish(group, host, title, days) do
    generate(
      huddl(group_id: group.id, title: title, actor: host, date: Date.add(eastern_today(), days))
    )
  end
end
