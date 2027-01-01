defmodule BrowserAdminOverviewSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import Huddlz.Test.BrowserHelpers
  import PhoenixTest

  @chart "[role='img'][aria-label^='People who joined']"

  step "I have the admin overview open on a phone", context do
    owner = generate(user(role: :user))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))

    generate(
      huddl(
        title: "Night walk",
        group_id: group.id,
        is_private: false,
        date: Date.add(eastern_today(), 3),
        actor: owner
      )
    )

    conn =
      context.conn
      |> sign_in(generate(user(role: :admin)))
      |> visit("/admin")
      |> assert_has(".phx-connected")
      |> assert_has("h2", text: "Looking back")

    Map.put(context, :conn, conn)
  end

  step "the chart of people who joined is out of the way", context do
    assert_browser(context.conn, "!document.querySelector(\"#{@chart}\").checkVisibility()")
    context
  end

  step "I ask to see it over time and open {string}", %{args: [feature]} = context do
    conn =
      context.conn
      |> click_button("See it over time")
      |> PhoenixTest.Playwright.click("summary:has-text('#{feature}')")

    Map.put(context, :conn, conn)
  end

  step "I switch to {string}", %{args: [period]} = context do
    Map.put(context, :conn, click_link(context.conn, period))
  end

  step "the chart of people who joined covers the last {int} months",
       %{args: [months]} = context do
    first_month =
      Date.utc_today()
      |> Date.beginning_of_month()
      |> Date.shift(month: 1 - months)
      |> Calendar.strftime("%b")

    assert_browser(context.conn, """
    (() => {
      const chart = document.querySelector("#{@chart}");
      return chart.checkVisibility() && chart.ariaLabel.includes("#{first_month}: ");
    })()
    """)

    context
  end

  step "I can read how the {string} is counted", %{args: [_feature]} = context do
    assert_browser(context.conn, """
    [...document.querySelectorAll("p")].some(p =>
      p.textContent.includes("Who watches what stays private") && p.checkVisibility())
    """)

    context
  end

  step "I pick the day with {string} on it and let go of it again",
       %{args: [title]} = context do
    conn =
      context.conn
      |> click_button("1 huddl")
      |> assert_has("button", text: "Back to up next")
      |> assert_has("#coming-up a", text: title)
      |> click_button("Back to up next")
      |> refute_has("button", text: "Back to up next")

    Map.put(context, :conn, conn)
  end

  step "the keyboard is at {string}", %{args: [heading]} = context do
    assert_browser(context.conn, "document.activeElement.textContent.trim() === '#{heading}'")
    context
  end
end
