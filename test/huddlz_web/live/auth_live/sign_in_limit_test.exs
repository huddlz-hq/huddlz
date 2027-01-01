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

    session
    |> try_again.()
    |> assert_has("*", text: "Incorrect email or password.")
    |> try_until_told_to_wait(try_again, 2 * limit)
    |> assert_has("*", text: "Too many tries. Wait a few minutes, then try again.")
    |> refute_has("*", text: "Incorrect email or password.")
  end

  # Tries are counted minute by minute, and a new minute may start on the way.
  # Twice as many as one minute allows is always too often in one of them.
  defp try_until_told_to_wait(session, try_again, most) do
    Enum.reduce_while(1..most, session, fn _try, session ->
      session = try_again.(session)
      told? = Phoenix.LiveViewTest.render(session.view) =~ "Too many tries."
      {if(told?, do: :halt, else: :cont), session}
    end)
  end
end
