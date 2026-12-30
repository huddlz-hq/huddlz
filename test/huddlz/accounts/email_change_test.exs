defmodule Huddlz.Accounts.EmailChangeTest do
  use Huddlz.DataCase, async: true
  alias AshAuthentication.Strategy.Password
  alias AshAuthentication.TokenResource
  alias Huddlz.Accounts
  alias Huddlz.Accounts.{EmailChange, Token, User}

  test "an old signup confirmation cannot restore the original address after a completed change" do
    user = generate(user_with_password(password: "Password123!"))
    assert_receive {:email, %Swoosh.Email{subject: "Confirm your email address"} = email}
    original_token = email_token(email, "Confirm my email")

    {:ok, _pending} =
      Accounts.change_email(user, "replacement-#{user.id}@example.com", "Password123!",
        actor: user
      )

    {old_token, new_token} =
      approval_tokens(to_string(user.email), "replacement-#{user.id}@example.com")

    assert {:ok, _} = EmailChange.approve(old_token)
    assert {:ok, completed} = EmailChange.approve(new_token)

    {:ok, strategy} = AshAuthentication.Info.strategy(User, :confirm_new_user)

    assert {:error, _} =
             AshAuthentication.Strategy.action(strategy, :confirm, %{"confirm" => original_token})

    assert Accounts.get_user!(user.id).email == completed.email
  end

  test "a password reset link sent to the original address cannot reset the password after a completed change" do
    user = generate(user_with_password(password: "Password123!"))
    original = to_string(user.email)
    replacement = "moved-#{user.id}@example.com"
    {:ok, _} = Accounts.change_email(user, replacement, "Password123!", actor: user)
    stale_token = reset_token(original)
    {old_token, new_token} = approval_tokens(original, replacement)
    assert {:ok, _} = EmailChange.approve(old_token)
    assert {:ok, _} = EmailChange.approve(new_token)

    assert {:error, _} = reset_password(stale_token)
    assert {:ok, %User{}} = sign_in(replacement)

    assert {:ok, _} = reset_password(reset_token(replacement))
    assert {:error, _} = sign_in(replacement)
  end

  test "a completed change ends a reset link stored the way they were before they had their own purpose, and no session" do
    user = generate(user_with_password(password: "Password123!"))
    original = to_string(user.email)
    replacement = "earlier-#{user.id}@example.com"
    {:ok, strategy} = AshAuthentication.Info.strategy(User, :password)
    {:ok, earlier_link} = Password.reset_token_for(strategy, user)
    new_session = session(user)
    old_session = session(user)
    age_until_days_left(old_session, 1)

    {:ok, _} = Accounts.change_email(user, replacement, "Password123!", actor: user)
    {old_token, new_token} = approval_tokens(original, replacement)
    assert {:ok, _} = EmailChange.approve(old_token)
    assert {:ok, _} = EmailChange.approve(new_token)

    assert {:error, _} = reset_password(earlier_link)
    assert {:ok, %User{}} = sign_in(replacement)
    assert signed_in?(new_session)
    assert signed_in?(old_session)
  end

  test "a reset link is refused at any other address, even when nothing revoked it" do
    user = generate(user_with_password(password: "Password123!"))
    original = to_string(user.email)
    link = reset_token(original)

    # The address moves the way a node of the previous release moves it:
    # without revoking the account's reset links.
    Ash.Seed.update!(user, %{email: "unrevoked-#{user.id}@example.com"})
    assert {:ok, _claims, User} = AshAuthentication.Jwt.verify(link, User)

    assert {:error, _} = reset_password(link)
    assert {:ok, %User{}} = sign_in("unrevoked-#{user.id}@example.com")
  end

  test "a reset link without a stored address binding requires fresh instructions" do
    user = generate(user_with_password(password: "Password123!"))

    {:ok, link, _claims} =
      AshAuthentication.Jwt.token_for_user(user, %{"act" => "reset_password_with_token"},
        token_lifetime: {3, :days},
        purpose: "password_reset"
      )

    assert {:error, _} = reset_password(link)
  end

  test "a password reset link survives an approval that leaves the change pending" do
    user = generate(user_with_password(password: "Password123!"))
    original = to_string(user.email)
    replacement = "pending-#{user.id}@example.com"
    {:ok, _} = Accounts.change_email(user, replacement, "Password123!", actor: user)
    token = reset_token(original)
    {_old_token, new_token} = approval_tokens(original, replacement)
    assert {:ok, _} = EmailChange.approve(new_token)

    assert {:ok, _} = reset_password(token)
  end

  test "replacement requests cannot combine approvals and queued mail keeps its original recipients" do
    user = generate(user_with_password(password: "Password123!"))
    first_email = "first-#{user.id}@example.com"
    second_email = "second-#{user.id}@example.com"
    {:ok, _} = Accounts.change_email(user, first_email, "Password123!", actor: user)
    {:ok, _} = Accounts.change_email(user, second_email, "Password123!", actor: user)
    {first_old, first_new} = approval_tokens(to_string(user.email), first_email)
    second_old = approval_token(to_string(user.email))
    second_new = approval_token(second_email)
    assert {:error, _} = EmailChange.approve(first_old)
    assert {:error, _} = EmailChange.approve(first_new)
    assert {:ok, pending} = EmailChange.approve(second_new)
    assert pending.email == user.email
    assert {:ok, completed} = EmailChange.approve(second_old)
    assert to_string(completed.email) == second_email
    assert {:error, _} = EmailChange.approve(second_new)
  end

  test "expired requests cannot complete or resend, even after one inbox approved" do
    user = generate(user_with_password(password: "Password123!"))
    new_email = "expired-#{user.id}@example.com"
    {:ok, _} = Accounts.change_email(user, new_email, "Password123!", actor: user)
    {old_token, new_token} = approval_tokens(to_string(user.email), new_email)
    {:ok, pending} = EmailChange.approve(old_token)

    expired =
      Ash.Seed.update!(pending, %{
        pending_email_change:
          Map.put(pending.pending_email_change, "expires_at", System.system_time(:second) - 1)
      })

    assert {:error, _} = EmailChange.approve(new_token)

    assert {:error, _} =
             expired
             |> Ash.Changeset.for_update(
               :resend_email_change,
               %{request_id: expired.pending_email_change["id"]},
               actor: expired
             )
             |> Ash.update()

    assert Accounts.get_user!(user.id).email == user.email
  end

  test "the fifth hourly resend is the last, even across replacement requests" do
    user = generate(user_with_password(password: "Password123!"))

    {:ok, pending} =
      Accounts.change_email(user, "limited-#{user.id}@example.com", "Password123!", actor: user)

    now = System.system_time(:second)

    pending =
      Ash.Seed.update!(pending, %{
        email_change_resends: [now - 61, now - 122, now - 183, now - 244]
      })

    assert {:ok, fifth} =
             pending
             |> Ash.Changeset.for_update(
               :resend_email_change,
               %{request_id: pending.pending_email_change["id"]},
               actor: pending
             )
             |> Ash.update()

    # Advance the fixture beyond the cooldown, keeping all five requests in the hour.
    fifth =
      Ash.Seed.update!(fifth, %{
        email_change_resends: Enum.map(fifth.email_change_resends, &(&1 - 61))
      })

    {:ok, replaced} =
      Accounts.change_email(fifth, "limited-again-#{user.id}@example.com", "Password123!",
        actor: fifth
      )

    assert {:error, _} =
             replaced
             |> Ash.Changeset.for_update(
               :resend_email_change,
               %{request_id: replaced.pending_email_change["id"]},
               actor: replaced
             )
             |> Ash.update()
  end

  test "sign-in, recovery and preferences stay with the original address until completion" do
    user = generate(user_with_password(password: "Password123!"))

    user =
      Ash.Seed.update!(user, %{
        confirmed_at: DateTime.utc_now(),
        notification_preferences: %{"huddl_reminder_24h" => false}
      })

    replacement = "identity-#{user.id}@example.com"
    {:ok, pending} = Accounts.change_email(user, replacement, "Password123!", actor: user)
    {old_token, new_token} = approval_tokens(to_string(user.email), replacement)
    assert pending.confirmed_at == user.confirmed_at
    assert {:ok, _} = sign_in(to_string(user.email))
    assert {:error, _} = sign_in(replacement)
    request_reset(replacement)
    refute_receive {:email, %Swoosh.Email{subject: "Reset your password"}}, 10
    request_reset(to_string(user.email))
    assert_receive {:email, %Swoosh.Email{subject: "Reset your password", to: [{"", original}]}}
    assert original == to_string(user.email)
    assert {:ok, partial} = EmailChange.approve(new_token)
    assert partial.confirmed_at == user.confirmed_at
    assert {:ok, completed} = EmailChange.approve(old_token)
    assert completed.confirmed_at
    assert completed.notification_preferences == %{"huddl_reminder_24h" => false}
    assert {:ok, _} = sign_in(replacement)
    assert {:error, _} = sign_in(to_string(user.email))
    request_reset(replacement)

    assert_receive {:email,
                    %Swoosh.Email{subject: "Reset your password", to: [{"", ^replacement}]}}
  end

  test "a stale signed-in record cannot request a change with a password that has been replaced" do
    user = generate(user_with_password(password: "Password123!"))

    user
    |> Ash.Changeset.for_update(
      :change_password,
      %{
        current_password: "Password123!",
        password: "Replacement123!",
        password_confirmation: "Replacement123!"
      },
      actor: user
    )
    |> Ash.update!()

    assert {:error, _} =
             Accounts.change_email(user, "stale-password-#{user.id}@example.com", "Password123!",
               actor: user
             )

    assert Accounts.get_user!(user.id).email == user.email
  end

  test "consumed approval links cannot approve again or report the still-pending request" do
    user = generate(user_with_password(password: "Password123!"))
    replacement = "single-use-#{user.id}@example.com"
    {:ok, _} = Accounts.change_email(user, replacement, "Password123!", actor: user)
    {old_token, new_token} = approval_tokens(to_string(user.email), replacement)
    assert {:ok, _} = EmailChange.approve(old_token)
    assert {:error, _} = EmailChange.approve(old_token)
    assert {:error, _} = EmailChange.report(old_token)
    assert {:ok, completed} = EmailChange.approve(new_token)
    assert to_string(completed.email) == replacement
  end

  test "a change cannot complete at the inbox of someone suspended since it was requested" do
    abuser = generate(user())
    inbox = "coins-#{abuser.id}@example.com"
    Ash.Seed.update!(abuser, %{email: inbox})
    user = generate(user_with_password(password: "Password123!"))
    replacement = "coins-#{abuser.id}+new@example.com"
    {:ok, _} = Accounts.change_email(user, replacement, "Password123!", actor: user)
    {old_token, new_token} = approval_tokens(to_string(user.email), replacement)
    assert {:ok, _} = EmailChange.approve(old_token)

    Accounts.suspend_user!(Accounts.get_user!(abuser.id), "Spam",
      actor: generate(user(role: :admin))
    )

    assert {:error, _} = EmailChange.approve(new_token)
    assert Accounts.get_user!(user.id).email == user.email
  end

  defp sign_in(email) do
    User
    |> Ash.Query.for_read(:sign_in_with_password, %{email: email, password: "Password123!"})
    |> Ash.read_one()
  end

  # Asks for a reset link and lets the queue mail it.
  defp request_reset(email) do
    User
    |> Ash.ActionInput.for_action(:request_password_reset_token, %{email: email})
    |> Ash.run_action!()

    Oban.drain_queue(queue: :notifications)
  end

  defp session(user) do
    {:ok, token, _claims} = AshAuthentication.Jwt.token_for_user(user, %{}, domain: Accounts)
    token
  end

  # A stored token as it will be when only `days_left` of its lifetime
  # remain: issued that much earlier, whatever lifetime it was issued with.
  defp age_until_days_left(token, days_left) do
    {:ok, %{"jti" => jti}} = AshAuthentication.Jwt.peek(token)

    %{num_rows: 1} =
      Huddlz.Repo.query!(
        """
        UPDATE tokens
        SET created_at = created_at - (expires_at - (now() + make_interval(days => $2))),
            expires_at = now() + make_interval(days => $2)
        WHERE jti = $1 AND expires_at > now() + make_interval(days => $2)
        """,
        [jti, days_left]
      )
  end

  # What authentication asks of a session token: still verifiable, and
  # still stored as a session.
  defp signed_in?(token) do
    with {:ok, %{"jti" => jti}, _resource} <- AshAuthentication.Jwt.verify(token, User),
         {:ok, [_stored]} <-
           TokenResource.Actions.get_token(Token, %{"jti" => jti, "purpose" => "user"}) do
      true
    else
      _ -> false
    end
  end

  defp reset_token(email) do
    request_reset(email)

    assert_receive {:email,
                    %Swoosh.Email{subject: "Reset your password", to: [{"", ^email}]} = message}

    email_token(message, "Reset password")
  end

  defp reset_password(token) do
    {:ok, strategy} = AshAuthentication.Info.strategy(User, :password)

    AshAuthentication.Strategy.action(strategy, :reset, %{
      "reset_token" => token,
      "password" => "Replaced123!",
      "password_confirmation" => "Replaced123!"
    })
  end

  defp approval_tokens(old_email, new_email) do
    Oban.drain_queue(queue: :notifications)
    {approval_token(old_email), approval_token(new_email)}
  end

  defp approval_token(recipient) do
    assert_receive {:email,
                    %Swoosh.Email{
                      subject: "Approve your huddlz email change",
                      to: [{"", ^recipient}]
                    } = email}

    email_token(email, "Review email change")
  end

  defp email_token(email, label) do
    [url] =
      email.html_body
      |> Floki.parse_document!()
      |> Floki.find("a")
      |> Enum.filter(&(Floki.text(&1) == label))
      |> Floki.attribute("href")

    url |> URI.parse() |> Map.fetch!(:path) |> String.split("/") |> List.last()
  end
end
