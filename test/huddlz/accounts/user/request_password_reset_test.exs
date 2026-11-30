defmodule Huddlz.Accounts.User.RequestPasswordResetTest do
  use Huddlz.DataCase, async: true

  alias Ash.Resource.Actions.Implementation.Context
  alias Huddlz.Accounts.User
  alias Huddlz.Accounts.User.Actions.RequestPasswordReset

  defmodule ProbeSender do
    @moduledoc false
    use AshAuthentication.Sender

    @impl true
    def send(user, token, opts) do
      Kernel.send(opts[:probe], {:reset_link, user, token, opts})
      :ok
    end
  end

  test "the reset link goes out through the sender the password strategy is configured with" do
    user = generate(user_with_password(password: "Password123!"))
    strategy = AshAuthentication.Info.strategy!(User, :password)
    resettable = %{strategy.resettable | sender: {ProbeSender, probe: self()}}

    input =
      Ash.ActionInput.for_action(
        User,
        :request_password_reset_token,
        %{email: to_string(user.email)},
        context: %{requested_from: :settings}
      )

    assert :ok =
             RequestPasswordReset.run(
               input,
               [strategy: %{strategy | resettable: resettable}],
               %Context{tenant: "a-tenant"}
             )

    assert_received {:reset_link, %User{id: id}, token, opts}
    assert id == user.id

    assert {:ok, %{"act" => "reset_password_with_token"}, User} =
             AshAuthentication.Jwt.verify(token, User)

    assert opts[:probe] == self()
    assert opts[:context].requested_from == :settings
    assert opts[:tenant] == "a-tenant"
    refute_received {:email, %Swoosh.Email{subject: "Reset your password"}}
  end
end
