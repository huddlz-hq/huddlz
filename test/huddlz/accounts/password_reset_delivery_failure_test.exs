defmodule Huddlz.Accounts.PasswordResetDeliveryFailureTest do
  # Swaps the mailer for the whole node, so it cannot run beside other tests.
  use Huddlz.DataCase, async: false

  alias Huddlz.Accounts.User

  defmodule RefusingMailer do
    @moduledoc false
    use Swoosh.Adapter

    @impl true
    def deliver(email, config) do
      send(config[:probe], {:refused, email})
      {:error, :mailer_down}
    end
  end

  test "a send that fails is tried again, and only the link that gets mailed works" do
    user = generate(user_with_password(password: "Password123!"))
    address = to_string(user.email)
    mailer = Application.get_env(:huddlz, Huddlz.Mailer)
    on_exit(fn -> Application.put_env(:huddlz, Huddlz.Mailer, mailer) end)

    User
    |> Ash.ActionInput.for_action(:request_password_reset_token, %{email: address})
    |> Ash.run_action!()

    Application.put_env(:huddlz, Huddlz.Mailer, adapter: RefusingMailer, probe: self())
    assert %{failure: 1, success: 0} = Oban.drain_queue(queue: :notifications)
    assert_received {:refused, %Swoosh.Email{to: [{"", ^address}]} = refused}

    Application.put_env(:huddlz, Huddlz.Mailer, mailer)
    assert %{success: 1} = Oban.drain_queue(queue: :notifications, with_scheduled: true)

    assert_received {:email,
                     %Swoosh.Email{subject: "Reset your password", to: [{"", ^address}]} = mailed}

    assert {:error, _} = reset_password(link_token(refused))
    assert {:ok, _} = reset_password(link_token(mailed))
  end

  defp reset_password(token) do
    {:ok, strategy} = AshAuthentication.Info.strategy(User, :password)

    AshAuthentication.Strategy.action(strategy, :reset, %{
      "reset_token" => token,
      "password" => "Replaced123!",
      "password_confirmation" => "Replaced123!"
    })
  end

  defp link_token(email) do
    [_, token] = Regex.run(~r{/reset/([^\s"'<>]+)}, email.html_body)
    token
  end
end
