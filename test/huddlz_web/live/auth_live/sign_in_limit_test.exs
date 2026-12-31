defmodule HuddlzWeb.AuthLive.SignInLimitTest do
  # async: false, since the limit is counted for the whole app.
  use HuddlzWeb.ConnCase, async: false

  import Huddlz.RateLimitTestHelper

  setup do
    enable_rate_limiting()
  end

  test "someone who tried too often is told to wait, not that they mistyped", %{conn: conn} do
    email = "often-#{System.unique_integer([:positive])}@example.com"
    limit = Application.fetch_env!(:huddlz, :auth_rate_limits)[:sign_in][:limit]

    session =
      conn
      |> visit(~p"/sign-in")
      |> fill_in("Email", with: email)

    try_again = &(&1 |> fill_in("Password", with: "wrong-password") |> click_button("Sign in"))

    session =
      Enum.reduce(1..limit, session, fn _try, session ->
        session |> try_again.() |> assert_has("*", text: "Incorrect email or password.")
      end)

    session
    |> try_again.()
    |> assert_has("*", text: "Too many tries. Wait a few minutes, then try again.")
    |> refute_has("*", text: "Incorrect email or password.")
  end
end
