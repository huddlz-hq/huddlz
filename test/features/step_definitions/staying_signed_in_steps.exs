defmodule StayingSignedInSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Phoenix.ConnTest
  import PhoenixTest, only: [assert_path: 2, visit: 2]

  alias Huddlz.Test.Helpers.Authentication

  @endpoint HuddlzWeb.Endpoint
  @day 24 * 60 * 60

  # The browser is a jar of cookies, each with the time it lasts until. These
  # steps make the requests themselves, because only a response says how long
  # the browser may keep a cookie.
  step "I sign in on my browser as {string} with password {string}",
       %{args: [email, password]} = context do
    params = %{"user" => %{"email" => email, "password" => password}}
    conn = post(build_conn(), "/auth/user/password/sign_in", params)

    assert Phoenix.Flash.get(conn.assigns.flash, :info) == "You are now signed in"
    Map.merge(context, %{clock: 0, jar: keep_cookies(%{}, conn, 0)})
  end

  step "I sign out of my browser", %{jar: jar, clock: clock} = context do
    conn = jar |> browser() |> delete("/sign-out")
    Map.put(context, :jar, keep_cookies(jar, conn, clock))
  end

  step "using huddlz renews my browser's cookie", %{jar: jar, clock: clock} = context do
    conn = jar |> browser() |> post("/account/confirmation/hide")
    renewed = keep_cookies(jar, conn, clock)

    assert renewed != jar
    Map.put(context, :jar, renewed)
  end

  step "I close my browser and come back {int} day(s) after signing in",
       %{args: [days], jar: jar} = context do
    clock = days * @day
    Authentication.pass_time(clock)

    # Closing the browser drops cookies that came without a lifetime.
    jar = Map.filter(jar, fn {_name, {_value, until}} -> is_integer(until) and until > clock end)
    session = jar |> browser() |> visit("/profile")

    Map.merge(context, %{clock: clock, jar: jar, conn: session, session: session})
  end

  step "I am still signed in", %{session: session} = context do
    assert_path(session, "/profile")
    context
  end

  defp browser(jar) do
    Enum.reduce(jar, build_conn(), fn {name, {value, _until}}, conn ->
      put_req_cookie(conn, name, value)
    end)
  end

  defp keep_cookies(jar, conn, clock) do
    Enum.reduce(conn.resp_cookies, jar, fn {name, cookie}, jar ->
      until = if max_age = cookie[:max_age], do: clock + max_age
      Map.put(jar, name, {cookie[:value], until})
    end)
  end
end
