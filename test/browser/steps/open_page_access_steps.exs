defmodule BrowserOpenPageAccessSteps do
  use Cucumber.StepDefinition
  use Fluffy.Assert

  import Fluffy, except: [step: 3]
  import Fluffy.Locator
  import Huddlz.Generator
  import Huddlz.Test.BrowserHelpers

  alias Fluffy.Playwright.Keyboard
  alias Huddlz.Accounts

  step "I have the admin Users page open in a browser", %{session: session} do
    me = generate(user(role: :admin, display_name: "Alex Admin"))
    generate(user(display_name: "Riley Roster"))

    session
    |> sign_in(me)
    |> visit("/admin/users")
    |> assert_has(by_text("Riley Roster"))

    %{me: me}
  end

  step "another administrator removes my administrator role", context do
    Accounts.update_role!(context.me, :user, actor: generate(user(role: :admin)))
    :ok
  end

  step "the browser takes me out of the admin area", %{session: session} do
    session
    |> assert_has(by_text("You don't have access to the admin area."))
    |> assert(page_path("/agenda"))
    |> refute_has(by_text("Riley Roster"))

    :ok
  end

  step "I have my profile open in a browser", %{session: session} do
    me = generate(user(display_name: "Morgan Member"))

    session
    |> sign_in(me)
    |> visit("/agenda")
    |> visit("/profile")
    |> refute_has(admin_link())

    %{me: me, history_length: Fluffy.Playwright.evaluate(session, "window.history.length")}
  end

  step "I have skipped to the page content with the keyboard", %{session: session} do
    session
    |> Keyboard.press("Tab")
    |> Keyboard.press("Enter")
    |> assert(focused(by_css("#main-content")))
    |> assert(page_url(&(&1.fragment == "main-content")))

    %{history_length: Fluffy.Playwright.evaluate(session, "window.history.length")}
  end

  step "the address still points at the page content", %{session: session} do
    assert(session, page_url(&(&1.path == "/profile" and &1.fragment == "main-content")))
    :ok
  end

  step "an administrator makes me an administrator", context do
    Accounts.update_role!(context.me, :admin, actor: generate(user(role: :admin)))
    :ok
  end

  step "my open profile offers the admin area", %{session: session} do
    session
    |> assert_has(admin_link())
    |> assert(page_path("/profile"))
    |> assert_has(by_role(:heading, "Profile", level: 1))

    :ok
  end

  step "going back does not land on the same page again", %{session: session} = context do
    assert_browser(session, "window.history.length === #{context.history_length}")
    :ok
  end

  defp admin_link, do: by_css("a[href='/admin']")
end
