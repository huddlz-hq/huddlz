defmodule PendingEmailChangeSteps do
  use Cucumber.StepDefinition
  import ExUnit.Assertions
  import PhoenixTest

  alias AshAuthentication.Strategy.Password
  alias Huddlz.Accounts.PasswordReset

  step "I approve the email change from {string}", %{args: [recipient]} = context do
    context = open_link(context, recipient)
    session = click_button(context.session, "Approve email change")
    Map.merge(context, %{session: session, conn: session})
  end

  step "I open the email-change link sent to {string}", %{args: [recipient]} = context do
    open_link(context, recipient)
  end

  step "I open the email-change link sent to {string} in a signed-out browser",
       %{args: [recipient]} = context do
    open_link(%{context | session: Phoenix.ConnTest.build_conn()}, recipient)
  end

  step "a password reset link was sent to {string}", %{args: [recipient]} = context do
    Phoenix.ConnTest.build_conn()
    |> visit("/reset")
    |> within("#reset-password-form", &fill_in(&1, "Email", with: recipient))
    |> click_button("Send reset instructions")

    Oban.drain_queue(queue: :notifications)

    email =
      receive do
        {:email, %Swoosh.Email{subject: "Reset your password", to: [{"", ^recipient}]} = email} ->
          email
      after
        100 -> flunk("No password reset email received for #{recipient}")
      end

    [url] =
      email.html_body
      |> Floki.parse_document!()
      |> Floki.find("a")
      |> Enum.filter(&(Floki.text(&1) == "Reset password"))
      |> Floki.attribute("href")

    Map.put(context, :reset_path, URI.parse(url).path)
  end

  step "that password reset link is opened in a signed-out browser", context do
    session = visit(Phoenix.ConnTest.build_conn(), context.reset_path)
    Map.merge(context, %{session: session, conn: session})
  end

  step "the previous release also sent reset instructions to {string}",
       %{args: [address]} = context do
    user = Huddlz.Accounts.get_by_email!(address, authorize?: false)
    strategy = AshAuthentication.Info.strategy!(Huddlz.Accounts.User, :password)
    {:ok, link} = Password.reset_token_for(strategy, user)
    Map.put(context, :legacy_reset_path, "/reset/" <> link)
  end

  step "another reset request is waiting for {string}", %{args: [address]} = context do
    :ok = PasswordReset.request(address)
    context
  end

  step "the previous release completes an address change away from and back to {string}",
       %{args: [address]} = context do
    user = Huddlz.Accounts.get_by_email!(address, authorize?: false)

    # The fields written by a completed approval before it also revoked reset rows.
    for email <- ["moved@example.com", address], reduce: user do
      current ->
        Ash.Seed.update!(current, %{
          email: email,
          confirmed_at: DateTime.utc_now(),
          pending_email_change: nil
        })
    end

    context
  end

  step "I open the reset instructions sent by the previous release", context do
    session = visit(Phoenix.ConnTest.build_conn(), context.legacy_reset_path)
    Map.merge(context, %{session: session, conn: session})
  end

  step "the waiting request sends no reset instructions", context do
    assert %{success: 1, failure: 0} = Oban.drain_queue(queue: :notifications)
    refute_received {:email, %Swoosh.Email{subject: "Reset your password"}}
    context
  end

  defp open_link(context, recipient) do
    Oban.drain_queue(queue: :notifications)

    email =
      receive do
        {:email,
         %Swoosh.Email{subject: "Approve your huddlz email change", to: [{"", ^recipient}]} =
             email} ->
          email
      after
        100 -> flunk("No email-change approval received for #{recipient}")
      end

    [url] =
      email.html_body
      |> Floki.parse_document!()
      |> Floki.find("a")
      |> Enum.filter(&(Floki.text(&1) == "Review email change"))
      |> Floki.attribute("href")

    session =
      (context[:session] || context.conn)
      |> visit(URI.parse(url).path)

    Map.merge(context, %{session: session, conn: session})
  end
end
