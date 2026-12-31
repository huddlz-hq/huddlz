defmodule Huddlz.BotCheckTest do
  # async: false: the keys are set for the whole app.
  use HuddlzWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  alias Huddlz.BotCheck

  setup do
    Application.put_env(:huddlz, :turnstile, site_key: "site-key", secret_key: "secret-key")
    on_exit(fn -> Application.delete_env(:huddlz, :turnstile) end)
  end

  test "Cloudflare is asked about the answer the sign-up page sent", %{conn: conn} do
    test = self()

    Req.Test.stub(BotCheck, fn conn ->
      send(test, {:asked, conn.body_params})
      Req.Test.json(conn, %{"success" => true})
    end)

    {:ok, page, _html} = live(conn, "/register")

    page
    |> form("#registration-form",
      user: %{
        email: "answer+bot-check@example.com",
        display_name: "New Person",
        password: "Password123!",
        password_confirmation: "Password123!",
        legal_acceptance: true
      }
    )
    |> render_submit(%{user: %{bot_check: "the answer"}})

    assert_received {:asked, %{"secret" => "secret-key", "response" => "the answer"}}
  end

  test "everyone passes while Cloudflare can't say" do
    Req.Test.stub(BotCheck, &Plug.Conn.send_resp(&1, 502, "bad gateway"))

    assert capture_log(fn -> assert BotCheck.person?("the answer") end) =~ "no answer"
  end

  test "sign-ups go unchecked until both keys are set" do
    assert BotCheck.configured?()

    Application.put_env(:huddlz, :turnstile, site_key: "site-key", secret_key: nil)
    refute BotCheck.configured?()
  end
end
