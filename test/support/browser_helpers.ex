defmodule Huddlz.Test.BrowserHelpers do
  @moduledoc false

  def sign_in(session, member) do
    {:ok, token, _claims} =
      AshAuthentication.Jwt.token_for_user(member, %{}, domain: Huddlz.Accounts)

    Fluffy.add_session_cookie(session, %{
      "user_token" => token,
      "live_socket_id" => "users_sessions:#{Base.url_encode64(token)}"
    })
  end

  # Fill a field and leave it, as a person moving on does. LiveView doesn't
  # patch a focused input, so a step that checks what the server kept must
  # not leave the field focused.
  def fill_and_blur(session, field, value) do
    session
    |> Fluffy.fill(field, value)
    |> Fluffy.Playwright.blur(field)
  end

  # Observe actual browser state with a bounded wait; never simulate app behavior.
  def assert_browser(session, expression),
    do: Fluffy.Playwright.wait_for_function(session, expression, timeout: 5_000)
end
