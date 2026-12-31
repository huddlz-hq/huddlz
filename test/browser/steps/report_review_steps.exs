defmodule BrowserReportReviewSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import Huddlz.Test.BrowserHelpers
  import PhoenixTest
  import PhoenixTest.Playwright, only: [click: 2]

  alias Huddlz.Accounts
  alias PhoenixTest.Playwright

  step "I am reviewing a reported account in a browser", context do
    owner = generate(user(display_name: "Sam Rivera"))
    reporter = generate(user(display_name: "Ada Park"))
    admin = generate(user(role: :admin, display_name: "Alex Admin"))
    generate_group_with_members(owner: owner, members: [%{user: reporter, role: :member}])

    Accounts.report_account!(
      %{reported_user_id: owner.id, reason: :spam, details: "Repeated advertisements"},
      actor: reporter
    )

    conn =
      context.conn |> sign_in(admin) |> visit("/admin/reports") |> assert_has(".phx-connected")

    Map.merge(context, %{conn: conn, admin: admin, reported: owner})
  end

  step "the report review controls stay together", context do
    check_controls(context.conn)
    Playwright.screenshot(context.conn, "reports-#{size(context)}.png")
    context
  end

  step "I handle and reopen the report", context do
    conn =
      context.conn
      |> click_button("Review")
      |> click_button(".review-card button", "Mark handled")
      |> click_link("Handled")
      |> click_button("Review")
      |> click_button("Reopen")

    Map.put(context, :conn, conn)
  end

  step "the reopened report is ready for review", context do
    conn =
      context.conn
      |> assert_has(".review-card", text: "Repeated advertisements")
      |> assert_has(".review-card button", text: "Mark handled")
      |> assert_has(".review-card button", text: "Suspend account")
      |> assert_browser("!new URL(window.location.href).searchParams.has('account_id')")

    Map.put(context, :conn, conn)
  end

  step "members have reported six accounts, and the first one six more times", context do
    admin = generate(user(role: :admin, display_name: "Alex Admin"))
    person = generate(user())
    first = reported(person, "The first report")
    for _ <- 1..5, do: reported(generate(user()), "Another account")
    for _ <- 1..6, do: reported(person, "Another report")

    Map.merge(context, %{conn: sign_in(context.conn, admin), report: first})
  end

  step "I open the news of the first report in my browser", context do
    conn =
      context.conn
      |> visit("/notifications")
      |> assert_has("body .phx-connected")
      |> click("[id='notification-#{notice_of(context.report)}-open']")
      |> assert_has(".review-card", text: "The first report")

    Map.put(context, :conn, conn)
  end

  step "that report is open in front of me", context do
    assert_browser(context.conn, """
    (() => {
      const row = document.getElementById("report-#{context.report.id}").closest(".report-row")
      const name = row.querySelector(".row-title").getBoundingClientRect()
      const report = row.querySelector(".review-report")
      return document.elementFromPoint(name.x + 5, name.y + name.height / 2).closest(".row-title") &&
        report.textContent.includes("The first report") &&
        report.getBoundingClientRect().bottom <= innerHeight
    })()
    """)

    context
  end

  step "I review the first account and then the next one in my browser", context do
    conn =
      context.conn
      |> visit("/admin/reports")
      |> assert_has("body .phx-connected")
      |> click(".report-row:first-child button[phx-click='review']")
      |> assert_has(".report-row:first-child .review-card")
      |> click(".report-row:nth-child(2) button[phx-click='review']")
      |> assert_has(".report-row:nth-child(2) .review-card")

    Map.put(context, :conn, conn)
  end

  step "the next one's name and what to do about it are in view", context do
    assert_browser(context.conn, """
    (() => {
      const row = document.querySelector(".report-row:nth-child(2)")
      return [".row-title", ".review-actions"].every((part) => {
        const {x, y, height} = row.querySelector(part).getBoundingClientRect()
        return document.elementFromPoint(x + 5, y + height / 2)?.closest(part)
      })
    })()
    """)

    context
  end

  step "I review the suspended account in Users", context do
    Accounts.suspend_user!(context.reported, "Repeated advertisements", actor: context.admin)

    conn =
      context.conn
      |> visit("/admin/users?scope=suspended")
      |> assert_has(".phx-connected")
      |> click_button("Review")
      |> assert_has(".review-card a", text: "Reports about them")

    Map.put(context, :conn, conn)
  end

  step "the account review controls stay together", context do
    check_controls(context.conn)
    Playwright.screenshot(context.conn, "users-review-#{size(context)}.png")
    context
  end

  defp reported(person, details) do
    reporter = generate(user())
    generate_group_with_members(owner: person, members: [%{user: reporter, role: :member}])

    Accounts.report_account!(
      %{reported_user_id: person.id, reason: :spam, details: details},
      actor: reporter
    )
  end

  defp notice_of(report) do
    [admin] = Accounts.list_administrators!(authorize?: false)
    notices = Huddlz.Notifications.list_for_user!(actor: admin, page: false)
    Enum.find(notices, &(&1.payload["report_id"] == report.id)).id
  end

  defp size(context), do: if(Map.get(context, :mobile), do: "mobile", else: "desktop")

  defp check_controls(conn) do
    assert_browser(conn, """
    (() => {
      const row = document.querySelector('.member-row');
      const review = row.querySelector('button[phx-click="review"]').getBoundingClientRect();
      const menu = row.querySelector('.member-menu-trigger').getBoundingClientRect();
      return Math.abs((review.top + review.bottom) / 2 - (menu.top + menu.bottom) / 2) < 2 &&
        review.right <= menu.left &&
        document.documentElement.scrollWidth <= innerWidth;
    })()
    """)
  end
end
