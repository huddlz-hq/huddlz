defmodule StayingSignedInSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Phoenix.ConnTest
  import PhoenixTest, only: [assert_path: 2, visit: 2]

  alias Huddlz.Test.Helpers.Authentication

  @endpoint HuddlzWeb.Endpoint
  @day 24 * 60 * 60

  # These post the forms' own requests, because only the response itself says
  # how long the browser may keep each cookie.
  step "I sign in on my browser as {string} with password {string}",
       %{args: [email, password]} = context do
    conn =
      post(build_conn(), "/auth/user/password/sign_in", %{
        "user" => %{"email" => email, "password" => password}
      })

    assert Phoenix.Flash.get(conn.assigns.flash, :info) == "You are now signed in"
    Map.put(context, :browser, conn)
  end

  step "I sign out of my browser", %{browser: browser} = context do
    Map.put(context, :browser, browser |> recycle() |> delete("/sign-out"))
  end

  step "I close my browser and come back {int} day(s) later", %{args: [days]} = context do
    come_back(context, days)
  end

  step "I am still signed in", %{session: session} = context do
    assert_path(session, "/profile")
    context
  end

  # Closing the browser drops cookies without a lifetime; the rest last as long
  # as the response said they may.
  defp come_back(%{browser: browser} = context, days) do
    elapsed = days * @day
    Authentication.pass_time(elapsed)

    kept =
      for {name, %{value: value, max_age: max_age}} <- browser.resp_cookies,
          max_age > elapsed,
          do: {name, value}

    session =
      kept
      |> Enum.reduce(build_conn(), fn {name, value}, conn ->
        put_req_cookie(conn, name, value)
      end)
      |> visit("/profile")

    Map.merge(context, %{conn: session, session: session})
  end
end
