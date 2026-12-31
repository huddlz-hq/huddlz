defmodule SignUpBotsSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import ExUnit.Callbacks, only: [on_exit: 1]
  import Phoenix.ConnTest, only: [build_conn: 0, dispatch: 5, json_response: 2]
  import PhoenixTest

  alias Huddlz.Accounts.User
  alias Huddlz.BotCheck
  alias Plug.Conn

  require Ash.Query

  @endpoint HuddlzWeb.Endpoint
  @password "SuperSecret123!"

  # Addresses set aside for documentation, as the host would report them.
  @networks %{"on the library's Wi-Fi" => "203.0.113.20", "at home" => "198.51.100.7"}

  step "sign-ups are checked for bots", _context do
    Application.put_env(:huddlz, :turnstile, site_key: "site-key", secret_key: "secret-key")
    on_exit(fn -> Application.delete_env(:huddlz, :turnstile) end)
    check_says(false)
  end

  step "the check takes me for a person", _context, do: check_says(true)
  step "the check takes me for a bot", _context, do: check_says(false)

  step "the check is out of order", _context do
    Req.Test.stub(BotCheck, &Req.Test.transport_error(&1, :timeout))
  end

  step "I sign up on the library's Wi-Fi as {string}", %{args: [email]} = context,
    do: sign_up(context, conn_from("on the library's Wi-Fi"), email)

  step "I sign up at home as {string}", %{args: [email]} = context,
    do: sign_up(context, conn_from("at home"), email)

  step "I sign up in the app as {string}", %{args: [email]} = context,
    do: Map.put(context, :app_response, sign_up_in_app(build_conn(), email))

  step "I sign up in the app on the library's Wi-Fi as {string}", %{args: [email]} = context do
    conn = conn_from("on the library's Wi-Fi")
    Map.put(context, :app_response, sign_up_in_app(conn, email))
  end

  step "sign-ups are limited", _context, do: limit_sign_ups()

  step "{int} people signed up on the library's Wi-Fi today", %{args: [count]} do
    limit_sign_ups()
    sign_up_readers(count)
  end

  step "{int} other people sign up on the library's Wi-Fi today", %{args: [count]},
    do: sign_up_readers(count)

  step "I click {string} {int} more times", %{args: [label, count]} = context do
    session = Enum.reduce(1..count, context.session, fn _, page -> click_button(page, label) end)
    Map.merge(context, %{session: session, conn: session})
  end

  step "a bot signs up as {string} without opening the sign-up page", %{args: [email]} do
    dispatch(build_conn(), @endpoint, :post, "/auth/user/password/register", %{
      user: details(email)
    })

    :ok
  end

  step "the app should say there have been too many requests", context do
    assert %{"error" => "Too many requests" <> _} = json_response(context.app_response, 429)
    context
  end

  step "there should be an account for {string}", %{args: [email]} do
    assert account?(email)
    :ok
  end

  step "there should be no account for {string}", %{args: [email]} do
    refute account?(email)
    :ok
  end

  # Other scenarios sign up from the same places, so each starts its own count.
  defp limit_sign_ups do
    :ets.delete_all_objects(Huddlz.RateLimit.Local)
    Huddlz.RateLimitTestHelper.enable_rate_limiting()
  end

  defp sign_up_readers(count) do
    for number <- 1..count do
      conn = conn_from("on the library's Wi-Fi")
      assert %{status: 201} = sign_up_in_app(conn, "reader-#{number}+bots@example.com")
    end

    :ok
  end

  defp check_says(person?),
    do: Req.Test.stub(BotCheck, &Req.Test.json(&1, %{"success" => person?}))

  defp sign_up(context, conn, email) do
    session =
      conn
      |> visit("/register")
      |> fill_in("Email", with: email)
      |> fill_in("Display name", with: "New Person")
      |> fill_in("Password", with: @password)
      |> fill_in("Confirm password", with: @password)
      |> check(Huddlz.Legal.acceptance_text())
      |> click_button("Create account")

    Map.merge(context, %{session: session, conn: session})
  end

  defp sign_up_in_app(conn, email),
    do: dispatch(conn, @endpoint, :post, "/api/auth/register", details(email))

  defp details(email) do
    %{
      email: email,
      display_name: "New Person",
      password: @password,
      password_confirmation: @password,
      legal_acceptance: true
    }
  end

  defp conn_from(place),
    do: Conn.put_req_header(build_conn(), "fly-client-ip", @networks[place])

  defp account?(email),
    do: User |> Ash.Query.filter(email == ^email) |> Ash.exists?(authorize?: false)
end
