defmodule Huddlz.Accounts.User.Actions.RequestPasswordReset do
  @moduledoc """
  Asks for a password reset link to be mailed to the account behind an
  address, if there is one. The answer is the same either way, so it cannot
  be used to learn whether an address has an account.

  Stands in for the strategy's own implementation, which mints the link and
  mails it on the spot. Here the request is only recorded
  (`Huddlz.Accounts.PasswordReset.request/2`); the link is minted and
  mailed by a job, once it is committed. The address argument comes from
  the password strategy the action belongs to.
  """
  use Ash.Resource.Actions.Implementation

  alias AshAuthentication.Info
  alias Huddlz.Accounts.PasswordReset

  require Logger

  @impl true
  def run(input, _opts, context) do
    strategy = Info.strategy_for_action!(input.resource, input.action.name)
    address = Ash.ActionInput.get_argument(input, strategy.identity_field)

    with {:error, _error} <- PasswordReset.request(address, tenant: context.tenant) do
      Logger.warning("Could not record a password reset request")
    end

    :ok
  end
end
