defmodule Huddlz.Accounts.PasswordReset do
  @moduledoc """
  The password reset links behind an account.

  A link is the reset token the `:password` strategy checks, stored under
  its own purpose so an account's outstanding links can be told apart from
  its sessions (`issue/1`). The token names the account, not the address it
  was mailed to, so a link has to be revoked when that address stops being
  the account's (`revoke_links/1`): otherwise whoever reads the old inbox
  could still set a new password. Changing or resetting the password
  revokes every stored token of the account, these links included.
  """

  alias AshAuthentication.{Info, Jwt}
  alias Huddlz.Accounts.{Token, User}

  require Ash.Query

  @purpose "password_reset"

  @doc """
  Mint a reset link for the account at an address, if there is one:
  `{:ok, {user, token}}`, or `{:ok, nil}` when no account has it.

  The account row is locked from the lookup until the link is stored. An
  email change takes the same lock to complete, so it either finishes first,
  and no account is found at the address it left, or waits and revokes this
  link with the rest. The caller mails the link once this returns, which is
  after the commit.
  """
  def issue(email) do
    Ash.transaction(User, fn ->
      with {:ok, %User{} = user} <- locked_account(email),
           {:ok, token} <- mint(user) do
        {user, token}
      else
        {:ok, nil} -> nil
        {:error, error} -> Ash.DataLayer.rollback(User, error)
        :error -> Ash.DataLayer.rollback(User, :token_not_minted)
      end
    end)
  end

  defp locked_account(email) do
    User
    |> Ash.Query.new()
    |> Ash.Query.set_context(%{private: %{ash_authentication?: true}})
    |> Ash.Query.for_read(:get_by_email, %{email: email})
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one()
  end

  defp mint(%User{} = user) do
    %{resettable: resettable} = Info.strategy!(User, :password)

    with {:ok, token, _claims} <-
           Jwt.token_for_user(user, %{"act" => resettable.password_reset_action_name},
             token_lifetime: resettable.token_lifetime,
             purpose: @purpose
           ) do
      {:ok, token}
    end
  end

  @doc "Revoke every outstanding reset link of the account."
  def revoke_links(%User{} = user) do
    %{status: :success} =
      Token
      |> Ash.Query.filter(purpose == ^@purpose)
      |> Ash.bulk_update(
        :revoke_all_stored_for_subject,
        %{subject: AshAuthentication.user_to_subject(user)},
        authorize?: false,
        strategy: [:atomic, :atomic_batches, :stream],
        return_errors?: true,
        stop_on_error?: true
      )

    :ok
  end
end
