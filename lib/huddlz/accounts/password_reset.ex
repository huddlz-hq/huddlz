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

  alias AshAuthentication.{Info, Jwt, Utils}
  alias Huddlz.Accounts.{Token, User}

  require Ash.Query

  @purpose "password_reset"

  # Seconds. A row is stored just after its token is signed, so the lifetime
  # on record is never longer than the token's; this is only a margin.
  @storage_slack 60

  @doc """
  Mint a reset link for the account at an address, if there is one:
  `{:ok, {user, token}}`, or `{:ok, nil}` when no account has it.

  The account row is locked from the lookup until the link is stored. An
  email change takes the same lock to complete, so it either finishes first,
  and no account is found at the address it left, or waits and revokes this
  link with the rest. The caller mails the link once this returns, which is
  after the commit: issuing inside an enclosing transaction is refused,
  because there the commit would still be the caller's to make or undo.
  """
  def issue(email) do
    refuse_enclosing_transaction!()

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

  # The link is mailed once this returns, and that has to be after its row
  # is committed: a link mailed from inside a caller's transaction would
  # outlive a rollback with no row left for an email change to revoke.
  defp refuse_enclosing_transaction! do
    if Ash.DataLayer.in_transaction?(User) do
      raise ArgumentError,
            "a password reset link cannot be issued inside a transaction: " <>
              "it is mailed as soon as it is stored, so its row must commit first"
    end
  end

  defp locked_account(email) do
    User
    |> Ash.Query.new()
    |> Ash.Query.set_context(%{private: %{ash_authentication?: true}})
    |> Ash.Query.for_read(:get_by_email, %{email: email})
    |> Ash.Query.ensure_selected(Info.authentication_select_for_senders!(User))
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one()
  end

  defp mint(%User{} = user) do
    %{resettable: resettable} = strategy()

    with {:ok, token, _claims} <-
           Jwt.token_for_user(user, %{"act" => resettable.password_reset_action_name},
             token_lifetime: resettable.token_lifetime,
             purpose: @purpose
           ) do
      {:ok, token}
    end
  end

  @doc """
  Revoke every outstanding reset link of the account.

  Links minted before they had their own purpose are stored as `"user"`,
  like a session, and the stored row keeps none of the token's claims but
  its expiry. That is enough to tell them apart: a reset link is issued
  with the reset lifetime, which is shorter than a session's, so a `"user"`
  row that was issued with no more than the reset lifetime is one of those
  links. Sessions are left alone however close to expiry they are. The
  last such link expires one reset lifetime after this shipped; the second
  half of the filter can go then.
  """
  def revoke_links(%User{} = user) do
    earlier_lifetime = reset_lifetime() + @storage_slack

    %{status: :success} =
      Token
      |> Ash.Query.filter(
        purpose == ^@purpose or
          (purpose == "user" and
             expires_at <= datetime_add(created_at, ^earlier_lifetime, :second))
      )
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

  defp reset_lifetime do
    Utils.lifetime_to_seconds(strategy().resettable.token_lifetime)
  end

  defp strategy, do: Info.strategy!(User, :password)
end
