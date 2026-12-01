defmodule HuddlzWeb.ViewingApiTest do
  use HuddlzWeb.ConnCase, async: true

  alias HuddlzWeb.{ApiCase, McpCase}

  setup %{conn: conn} do
    admin = generate(user(role: :admin))
    person = generate(user())
    viewing = conn |> login(admin) |> post(~p"/admin/impersonations/#{person.id}")
    token = get_session(viewing, :user_token)
    conn = viewing |> recycle() |> put_req_header("authorization", "Bearer " <> token)
    %{conn: conn, token: token}
  end

  test "a viewing cannot submit reports or change blocks through JSON:API", %{conn: conn} do
    for {method, path} <- [
          {:post, "/api/json/account_reports"},
          {:post, "/api/json/account_reports/group"},
          {:post, "/api/json/account_reports/organizer"},
          {:post, "/api/json/blocks/group"},
          {:post, "/api/json/blocks/organizer"},
          {:delete, "/api/json/blocks/#{Ash.UUID.generate()}"}
        ] do
      assert dispatch(conn, @endpoint, method, path, %{}).status == 401
    end
  end

  test "a viewing cannot report an account through GraphQL or MCP", %{conn: conn, token: token} do
    assert ApiCase.gql_post(conn, "mutation { reportAccount(input: {}) { result { id } } }").status ==
             401

    for name <-
          ~w(report_account report_group report_organizer block_group_owner block_organizer unblock) do
      assert McpCase.post_rpc(%{key: token}, "tools/call", %{name: name, arguments: %{}}).status ==
               401
    end
  end

  test "a viewing credential cannot manage sign-in settings over HTTP", %{
    conn: conn,
    token: token
  } do
    for {method, path} <- [
          {:post, "/api/auth/register"},
          {:post, "/api/auth/sign_in"},
          {:post, "/api/auth/password_reset"},
          {:post, "/api/auth/api_keys"},
          {:delete, "/api/auth/api_keys/#{Ash.UUID.generate()}"},
          {:delete, "/api/auth/account"},
          {:delete, "/api/auth/sign_out"}
        ] do
      assert dispatch(conn, @endpoint, method, path, %{}).status == 401
    end

    for mutation <- ~w(changePassword changeEmail resendConfirmation) do
      assert ApiCase.gql_post(conn, "mutation { #{mutation}(id: \"self\") { result { id } } }").status ==
               401
    end

    for name <-
          ~w(set_password change_password change_email resend_email_change cancel_email_change
                   approve_email_change report_email_change confirm resend_confirmation delete_account
                   reset_password_with_token log_out_everywhere create_api_key revoke_api_key
                   register_with_password request_password_reset_token sign_in_with_password
                   sign_in_with_token sign_in_with_api_key) do
      assert McpCase.post_rpc(%{key: token}, "tools/call", %{name: name, arguments: %{}}).status ==
               401
    end
  end
end
