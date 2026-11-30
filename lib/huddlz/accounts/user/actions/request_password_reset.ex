defmodule Huddlz.Accounts.User.Actions.RequestPasswordReset do
  @moduledoc """
  Mails a password reset link to the account behind an address, if there is
  one. The answer is the same either way, so it cannot be used to learn
  whether an address has an account.

  Stands in for the strategy's own implementation so the link is issued by
  `Huddlz.Accounts.PasswordReset`, and mailed only once it is committed.
  Everything else comes from the password strategy the action belongs to,
  as it does there: the address argument, and the sender with its options,
  the action's context and the tenant.
  """
  use Ash.Resource.Actions.Implementation

  alias AshAuthentication.Info
  alias Huddlz.Accounts.PasswordReset
  alias Huddlz.Accounts.User

  require Logger

  @impl true
  def run(input, opts, context) do
    strategy =
      Keyword.get_lazy(opts, :strategy, fn ->
        Info.strategy_for_action!(input.resource, input.action.name)
      end)

    case PasswordReset.issue(Ash.ActionInput.get_argument(input, strategy.identity_field)) do
      {:ok, {%User{} = user, token}} -> send_link(strategy, user, token, input, context)
      {:ok, nil} -> :ok
      {:error, _error} -> Logger.warning("Could not issue a password reset link")
    end

    :ok
  end

  defp send_link(strategy, user, token, input, context) do
    {sender, send_opts} = strategy.resettable.sender

    send_opts =
      send_opts
      |> Keyword.put(:context, input.context)
      |> Keyword.put(:tenant, context.tenant)

    sender.send(user, token, send_opts)
  end
end
