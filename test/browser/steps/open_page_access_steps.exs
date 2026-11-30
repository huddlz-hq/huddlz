defmodule BrowserOpenPageAccessSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import Huddlz.Test.BrowserHelpers
  import ExUnit.Assertions
  import PhoenixTest
  import PhoenixTest.Playwright, only: [evaluate: 3, press: 3]

  alias Huddlz.Accounts

  step "I have the admin Users page open in a browser", context do
    me = generate(user(role: :admin, display_name: "Alex Admin"))
    generate(user(display_name: "Riley Roster"))

    conn =
      context.conn
      |> sign_in(me)
      |> visit("/admin/users")
      |> assert_has(".phx-connected")
      |> assert_has("*", text: "Riley Roster")

    Map.merge(context, %{conn: conn, me: me})
  end

  step "another administrator removes my administrator role", context do
    Accounts.update_role!(context.me, :user, actor: generate(user(role: :admin)))
    context
  end

  step "the browser takes me out of the admin area", context do
    conn =
      context.conn
      |> assert_has("*", text: "You don't have access to the admin area.")
      |> assert_path("/agenda")
      |> refute_has("*", text: "Riley Roster")

    Map.put(context, :conn, conn)
  end

  step "I have my profile open in a browser", context do
    me = generate(user(display_name: "Morgan Member"))

    conn =
      context.conn
      |> sign_in(me)
      |> visit("/agenda")
      |> visit("/profile")
      |> assert_has(".phx-connected")
      |> refute_has("a[href='/admin']")
      |> evaluate("window.history.length", &send(self(), {:history_length, &1}))

    assert_received {:history_length, history_length}
    Map.merge(context, %{conn: conn, me: me, history_length: history_length})
  end

  step "I have skipped to the page content with the keyboard", context do
    conn =
      context.conn
      |> press("body", "Tab")
      |> press(":focus", "Enter")
      |> assert_browser("document.activeElement.id === 'main-content'")
      |> assert_browser("window.location.hash === '#main-content'")
      |> evaluate("window.history.length", &send(self(), {:history_length, &1}))

    assert_received {:history_length, history_length}
    Map.merge(context, %{conn: conn, history_length: history_length})
  end

  step "the address still points at the page content", context do
    assert_browser(
      context.conn,
      "window.location.pathname + window.location.hash === '/profile#main-content'"
    )

    context
  end

  step "an administrator makes me an administrator", context do
    Accounts.update_role!(context.me, :admin, actor: generate(user(role: :admin)))
    context
  end

  step "my open profile offers the admin area", context do
    conn =
      context.conn
      |> assert_has("a[href='/admin']")
      |> assert_path("/profile")
      |> assert_has("h1", text: "Profile")

    Map.put(context, :conn, conn)
  end

  step "going back does not land on the same page again", context do
    conn =
      assert_browser(context.conn, "window.history.length === #{context.history_length}")

    Map.put(context, :conn, conn)
  end
end
