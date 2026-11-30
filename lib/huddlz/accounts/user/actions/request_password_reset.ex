defmodule Huddlz.Accounts.User.Actions.RequestPasswordReset do
  @moduledoc """
  Mails a password reset link to the account behind an address, if there is
  one. The answer is the same either way, so it cannot be used to learn
  whether an address has an account.

  Stands in for the strategy's own implementation so the link is minted by
  `Huddlz.Accounts.PasswordReset`, under its own purpose.
  """
  use Ash.Resource.Actions.Implementation

  alias Huddlz.Accounts.PasswordReset
  alias Huddlz.Accounts.User
  alias Huddlz.Accounts.User.Senders.SendPasswordResetEmail

  require Logger

  @impl true
  def run(input, _opts, _context) do
    with {:ok, %User{} = user} <- account(Ash.ActionInput.get_argument(input, :email)),
         {:ok, token} <- PasswordReset.mint(user) do
      SendPasswordResetEmail.send(user, token, [])
    else
      {:ok, nil} -> :ok
      _failure -> Logger.warning("Could not issue a password reset link")
    end

    :ok
  end

  defp account(email) do
    User
    |> Ash.Query.new()
    |> Ash.Query.set_context(%{private: %{ash_authentication?: true}})
    |> Ash.Query.for_read(:get_by_email, %{email: email})
    |> Ash.read_one()
  end
end
