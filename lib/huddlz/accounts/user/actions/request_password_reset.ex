defmodule Huddlz.Accounts.User.Actions.RequestPasswordReset do
  @moduledoc """
  Mails a password reset link to the account behind an address, if there is
  one. The answer is the same either way, so it cannot be used to learn
  whether an address has an account.

  Stands in for the strategy's own implementation so the link is issued by
  `Huddlz.Accounts.PasswordReset`, and mailed only once it is committed.
  """
  use Ash.Resource.Actions.Implementation

  alias Huddlz.Accounts.PasswordReset
  alias Huddlz.Accounts.User
  alias Huddlz.Accounts.User.Senders.SendPasswordResetEmail

  require Logger

  @impl true
  def run(input, _opts, _context) do
    case PasswordReset.issue(Ash.ActionInput.get_argument(input, :email)) do
      {:ok, {%User{} = user, token}} -> SendPasswordResetEmail.send(user, token, [])
      {:ok, nil} -> :ok
      {:error, _error} -> Logger.warning("Could not issue a password reset link")
    end

    :ok
  end
end
