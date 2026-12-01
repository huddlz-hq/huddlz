defmodule PasswordAuthenticationSteps do
  use Cucumber.StepDefinition

  import PhoenixTest
  import Huddlz.Generator

  alias AshAuthentication.Strategy.Password
  alias Huddlz.Accounts.{Confirmation, User}

  step "I open a password reset link containing my {string} token",
       %{args: [purpose]} = context do
    member = generate(user_with_password(password: "Password123!"))
    token = account_token(purpose, member)
    session = visit(context.conn, "/reset/" <> token)
    Map.merge(context, %{session: session, conn: session})
  end

  defp account_token("sign-in", member) do
    strategy = AshAuthentication.Info.strategy!(User, :password)

    {:ok, signed_in} =
      Password.Actions.sign_in(strategy, %{email: member.email, password: "Password123!"},
        context: %{token_type: :sign_in}
      )

    signed_in.__metadata__.token
  end

  defp account_token("email confirmation", member) do
    {:ok, token} = Confirmation.mint(member)
    token
  end

  step "I am on the registration page", context do
    session = context[:session] || context[:conn]
    session = session |> visit("/register")
    {:ok, Map.merge(context, %{session: session, conn: session})}
  end

  step "I am on the sign-in page", context do
    session = context[:session] || context[:conn]
    session = session |> visit("/sign-in")
    {:ok, Map.merge(context, %{session: session, conn: session})}
  end

  step "I fill in the password registration form with:", context do
    # Extract the table data from the context
    table_rows = context[:datatable][:raw] || context[:datatable][:rows] || []

    session = context[:session] || context[:conn]

    # Process each row as a key-value pair using the registration form
    session =
      within(session, "#registration-form", fn sess ->
        Enum.reduce(table_rows, sess, fn [field, value], s ->
          case field do
            "email" ->
              fill_in(s, "Email", with: value)

            "display_name" ->
              fill_in(s, "Display Name", with: value)

            "password" ->
              fill_in(s, "Password", with: value)

            "password_confirmation" ->
              fill_in(s, "Confirm Password", with: value)

            _ ->
              s
          end
        end)
      end)

    {:ok, Map.merge(context, %{session: session, conn: session})}
  end

  step "I fill in the password sign-in form with:", context do
    # Extract the table data from the context
    table_rows = context[:datatable][:raw] || context[:datatable][:rows] || []

    session = context[:session] || context[:conn]

    # Process each row as a key-value pair using the password sign-in form
    session =
      within(session, "#password-sign-in-form", fn sess ->
        Enum.reduce(table_rows, sess, fn [field, value], s ->
          case field do
            "email" ->
              fill_in(s, "Email", with: value)

            "password" ->
              fill_in(s, "Password", with: value)

            _ ->
              s
          end
        end)
      end)

    {:ok, Map.merge(context, %{session: session, conn: session})}
  end

  step "a user exists with email {string} and password {string}",
       %{args: [email, password]} = context do
    _user = generate(user_with_password(email: email, password: password))
    {:ok, context}
  end

  step "a confirmed user exists with email {string} and password {string}",
       %{args: [email, password]} = context do
    # Generate a user with password and immediately confirm them
    user = generate(user_with_password(email: email, password: password))

    # Manually update the user to be confirmed since the generator doesn't have confirm action
    # We'll use Ecto directly since Ash doesn't have a simple update action for this
    user
    |> Ecto.Changeset.change(%{confirmed_at: DateTime.utc_now()})
    |> Huddlz.Repo.update!()

    {:ok, context}
  end

  step "I am signed in as {string} with password {string}",
       %{args: [email, password]} = context do
    # Create user with password
    user = generate(user_with_password(email: email, password: password))

    session = context[:session] || context[:conn]
    # Sign in
    session =
      session
      |> visit("/sign-in")
      |> within("#password-sign-in-form", fn s ->
        s
        |> fill_in("Email", with: email)
        |> fill_in("Password", with: password)
        |> click_button("Sign in")
      end)

    # Follow redirect to home page after successful sign-in
    session = visit(session, "/")

    {:ok, Map.merge(context, %{session: session, conn: session, current_user: user})}
  end

  step "I go to my profile page", context do
    session = context[:session] || context[:conn]
    session = session |> visit("/profile")
    {:ok, Map.merge(context, %{session: session, conn: session})}
  end

  step "I fill in the password form with:", context do
    # Extract the table data from the context
    table_rows = context[:datatable][:raw] || context[:datatable][:rows] || []

    session = context[:session] || context[:conn]

    # Use within to scope to the password form by its ID
    session =
      within(session, "#password-form", fn sess ->
        Enum.reduce(table_rows, sess, fn [field, value], s ->
          case field do
            "current_password" ->
              fill_in(s, "Current password", with: value)

            "password" ->
              fill_in(s, "New password", with: value)

            "password_confirmation" ->
              fill_in(s, "Confirm new password", with: value)

            _ ->
              s
          end
        end)
      end)

    {:ok, Map.merge(context, %{session: session, conn: session})}
  end

  step "I submit the password form", context do
    session = context[:session] || context[:conn]

    # Click the submit button within the password form
    # The button text changes based on whether user has a password
    session =
      within(session, "#password-form", fn s ->
        # Try both possible button texts
        try do
          click_button(s, "Set password")
        rescue
          _ -> click_button(s, "Update password")
        end
      end)

    {:ok, Map.merge(context, %{session: session, conn: session})}
  end

  step "the password fields should be empty", context do
    session = context[:session] || context[:conn]

    session
    |> assert_has("#password-form input[name='form[current_password]'][value='']")
    |> assert_has("#password-form input[name='form[password]'][value='']")
    |> assert_has("#password-form input[name='form[password_confirmation]'][value='']")

    {:ok, context}
  end

  step "I submit the password sign-in form", context do
    session = context[:session] || context[:conn]

    # Click the sign in button within the password form
    session =
      within(session, "#password-sign-in-form", fn s ->
        click_button(s, "Sign in")
      end)

    # PhoenixTest should handle redirects automatically
    {:ok, Map.merge(context, %{session: session, conn: session})}
  end

  step "I should be signed in", context do
    session = context[:session] || context[:conn]

    # Chrome-agnostic post-sign-in check. The v3 topbar shows Sign in / Sign up
    # for anonymous users only; once signed in, those buttons are gone.
    refute_has(session, "a", text: "Sign in")

    {:ok, Map.merge(context, %{session: session, conn: session})}
  end

  step "I should not be signed in", context do
    session = context[:session] || context[:conn]
    # No "Sign out" link in any chrome (legacy or v3) means we're not signed in.
    refute_has(session, "a", text: "Sign out")
    {:ok, context}
  end

  step "I should see the password sign-in form", context do
    session = context[:session] || context[:conn]
    assert_has(session, "form#password-sign-in-form")
    assert_has(session, "h1", text: "Sign in")
    {:ok, context}
  end

  step "I should see the password registration form", context do
    session = context[:session] || context[:conn]
    assert_has(session, "form#registration-form")
    assert_has(session, "input#user_email")
    assert_has(session, "input#user_password")
    assert_has(session, "input#user_password_confirmation")
    {:ok, context}
  end

  step "I should receive a password reset email for {string}", %{args: [email]} = context do
    Oban.drain_queue(queue: :notifications)

    # Debug - let's see what emails were sent
    # First try to assert any email was sent at all
    try do
      Swoosh.TestAssertions.assert_email_sent()
    rescue
      _e ->
        reraise "No emails were sent at all! Password reset didn't trigger email.", __STACKTRACE__
    end

    # Now find the password reset email among potentially multiple emails
    # We'll use a try/rescue pattern to check for the email
    try do
      reset_link =
        Swoosh.TestAssertions.assert_email_sent(fn sent_email ->
          # This function needs to return truthy only for the email we want
          if sent_email.to == [{"", email}] && sent_email.subject == "Reset your password" do
            # Extract the reset link if this is the right email
            case Regex.run(~r{(https?://[^/]+/reset/[^\s"'<>]+)}, sent_email.html_body) do
              [_, url] -> url
              _ -> false
            end
          else
            false
          end
        end)

      {:ok, Map.put(context, :reset_link, reset_link)}
    rescue
      _e ->
        # If the email wasn't found, that means it wasn't sent
        reraise "No password reset email found for #{email}. Check that the user exists and password reset was triggered.",
                __STACKTRACE__
    end
  end

  step "I click the password reset link in the email", context do
    session = context[:session] || context[:conn]
    reset_link = context[:reset_link] || raise "No reset link found in context"

    session = visit(session, reset_link)
    {:ok, Map.merge(context, %{session: session, conn: session})}
  end

  step "I should be on the password reset confirmation page", context do
    session = context[:session] || context[:conn]
    # Using default Ash Authentication reset page now
    # Just verify we can see the form
    assert_has(session, "button", text: "Reset password")
    {:ok, context}
  end

  step "I submit the password reset form", context do
    session = context[:session] || context[:conn]

    session =
      within(session, "#reset-password-confirm-form", fn s ->
        click_button(s, "Reset password")
      end)

    {:ok, Map.merge(context, %{session: session, conn: session})}
  end

  step "I fill in the new password form with:", context do
    table_rows = context[:datatable][:raw] || context[:datatable][:rows] || []
    session = context[:session] || context[:conn]

    session =
      within(session, "#reset-password-confirm-form", fn sess ->
        Enum.reduce(table_rows, sess, fn [field, value], s ->
          case field do
            "password" ->
              fill_in(s, "New password", with: value)

            "password_confirmation" ->
              fill_in(s, "Confirm new password", with: value)

            _ ->
              s
          end
        end)
      end)

    {:ok, Map.merge(context, %{session: session, conn: session})}
  end
end
