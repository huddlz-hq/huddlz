defmodule HuddlzWeb.BasicPasswordResetTest do
  use HuddlzWeb.ConnCase, async: true
  import Swoosh.TestAssertions
  import PhoenixTest

  alias Huddlz.Accounts.User

  describe "password reset flow" do
    test "user can request and receive password reset email", %{conn: conn} do
      # Create and confirm a user
      {:ok, user} =
        User
        |> Ash.Changeset.for_create(:register_with_password, %{
          email: "test+password-reset@example.com",
          password: "oldpassword123",
          password_confirmation: "oldpassword123",
          display_name: "Test User",
          legal_acceptance: true
        })
        |> Ash.create()

      # Clear confirmation email
      assert_email_sent()

      # Confirm user
      user
      |> Ecto.Changeset.change(%{confirmed_at: DateTime.utc_now()})
      |> Huddlz.Repo.update!()

      # Visit the password reset page
      session =
        conn
        |> visit("/reset")
        |> fill_in("Email", with: "test+password-reset@example.com")
        |> click_button("Send reset instructions")

      # Should show success message
      assert_has(session, "*", text: "If an account exists for that email")

      # The reset email goes out through the queue
      Oban.drain_queue(queue: :notifications)

      assert_email_sent(fn email ->
        email.to == [{"", "test+password-reset@example.com"}] &&
          email.subject == "Reset your password" &&
          email.html_body =~ "/reset/"
      end)
    end

    test "password reset shows form with valid token", %{conn: conn} do
      # Create user and get reset token
      {:ok, user} =
        User
        |> Ash.Changeset.for_create(:register_with_password, %{
          email: "form.test@example.com",
          password: "oldpassword123",
          password_confirmation: "oldpassword123",
          display_name: "Form Test User",
          legal_acceptance: true
        })
        |> Ash.create()

      assert_email_sent()

      user
      |> Ecto.Changeset.change(%{confirmed_at: DateTime.utc_now()})
      |> Huddlz.Repo.update!()

      # Request reset
      conn
      |> visit("/reset")
      |> fill_in("Email", with: "form.test@example.com")
      |> click_button("Send reset instructions")

      Oban.drain_queue(queue: :notifications)

      # Get reset link
      reset_link =
        assert_email_sent(fn email ->
          if email.subject == "Reset your password" do
            case Regex.run(~r{<a href="([^"]+)"}, email.html_body) do
              [_, url] -> url
              _ -> false
            end
          else
            false
          end
        end)

      %{path: reset_path} = URI.parse(reset_link)

      # Visit reset link
      session = visit(conn, reset_path)

      # Should show the password reset form
      assert_has(session, "h1", text: "Set a new password")
      assert_has(session, "input[type='password']")
      assert_has(session, "button", text: "Reset password")

      # Once the account is at another address, the link is for nobody
      Ash.Seed.update!(user, %{email: "form.moved@example.com"})

      conn
      |> visit(reset_path)
      |> refute_has("h1", text: "Set a new password")
      |> refute_has("input[type='password']")
    end

    test "invalid token shows error immediately", %{conn: conn} do
      # Visit with an invalid token - now caught on mount
      session = visit(conn, "/reset/invalid-token-123")

      # Should show the invalid state immediately
      assert_has(session, "*", text: "This password reset link is invalid or has expired")
    end

    test "a stored reset link for a different action requires fresh instructions", %{conn: conn} do
      member = generate(user(confirmed_at: nil))

      binding = %{
        "email" => Ash.CiString.to_comparable_string(member.email),
        "confirmed_at" => nil
      }

      {:ok, token, _claims} =
        AshAuthentication.Jwt.token_for_user(member, %{"act" => "other_reset_action"},
          purpose: "password_reset",
          context: %{password_reset_binding: binding}
        )

      conn
      |> visit("/reset/" <> token)
      |> assert_has("*", text: "This password reset link is invalid or has expired")
      |> refute_has("*", text: "Set a new password")
    end

    test "password reset with non-existent email still shows success", %{conn: conn} do
      # For security, we don't reveal if an email exists
      session =
        conn
        |> visit("/reset")
        |> fill_in("Email", with: "nonexistent@example.com")
        |> click_button("Send reset instructions")

      # Should show same success message as valid email
      assert_has(session, "*", text: "If an account exists for that email")

      # No email should be sent
      refute_email_sent()
    end
  end
end
