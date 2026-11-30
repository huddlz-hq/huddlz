defmodule Huddlz.Accounts.PasswordReset do
  @moduledoc """
  The password reset links behind an account.

  A link is the reset token the `:password` strategy checks, stored under
  its own purpose so an account's outstanding links can be told apart from
  its sessions. The token names the account, not the address it was mailed
  to, so a link has to be revoked when that address stops being the
  account's (`revoke_links/1`): otherwise whoever reads the old inbox could
  still set a new password. Changing or resetting the password revokes
  every stored token of the account, these links included.

  Asking for a link (`request/2`) only queues a job. The job mints the link
  (`issue/3`), commits it, and then mails it, so a link that reaches an
  inbox always has a stored row an email change can revoke.
  """

  alias AshAuthentication.{Info, Jwt, Utils}
  alias Huddlz.Accounts.{PasswordResetDelivery, Token, User}

  require Ash.Query

  @purpose "password_reset"

  # Seconds. A row is stored just after its token is signed, so the lifetime
  # on record is never longer than the token's; this is only a margin.
  @storage_slack 60

  @doc """
  Record that a reset link was asked for at an address. Nothing is minted
  or mailed here: when an account has the address, a
  `Huddlz.Accounts.PasswordResetDelivery` job is queued for it, and the job
  does both.

  The job is inserted on the caller's connection, so it is part of whatever
  the caller is doing: if that work is rolled back the job goes with it and
  no mail is sent, and if it commits the job runs afterwards, in a
  transaction of its own.

  Requests are not folded together: each one the rate limit lets through
  is one mail, as it was when the request mailed the link itself.
  """
  def request(email, opts \\ []) do
    with {:ok, %User{} = user} <- account(email, opts[:tenant]),
         {:ok, _job} <- Oban.insert(PasswordResetDelivery.new(job_args(user, email, opts))) do
      :ok
    else
      {:ok, nil} -> :ok
      {:error, error} -> {:error, error}
    end
  end

  defp job_args(user, email, opts) do
    args = %{user_id: user.id, email: to_string(email)}
    if tenant = opts[:tenant], do: Map.put(args, :tenant, tenant), else: args
  end

  @doc """
  Mint a reset link for an account, if it still has the address the link
  was asked for: `{:ok, {user, token}}`, or `{:ok, nil}` when the account
  is gone or its address has changed.

  The account row is locked from the lookup until the link is stored. An
  email change takes the same lock to complete, so it either finishes first,
  and the account is no longer found at the address it left, or waits and
  revokes this link with the rest.

  `replace_earlier?: true` revokes the account's outstanding links first,
  under the same lock. A delivery that is being retried asks for it: the
  attempt before it stored a link and may or may not have got it mailed,
  and nothing of that link was kept to pick it out by.

  Only `Huddlz.Accounts.PasswordResetDelivery` calls this. The link must be
  committed before it is mailed, and a queued job is where that holds:
  nothing around it can still roll the stored row back.
  """
  def issue(user_id, email, opts \\ []) do
    Ash.transaction(User, fn ->
      with {:ok, %User{} = user} <- locked_account(user_id, email, opts[:tenant]),
           :ok <- revoke_earlier(user, opts[:replace_earlier?]),
           {:ok, token} <- mint(user) do
        {user, token}
      else
        {:ok, nil} -> nil
        {:error, error} -> Ash.DataLayer.rollback(User, error)
        :error -> Ash.DataLayer.rollback(User, :token_not_minted)
      end
    end)
  end

  defp revoke_earlier(%User{} = user, true), do: revoke_links(user)
  defp revoke_earlier(_user, _keep), do: :ok

  defp account(email, tenant) do
    email
    |> at_address(tenant)
    |> Ash.Query.select([:id])
    |> Ash.read_one()
  end

  defp locked_account(user_id, email, tenant) do
    email
    |> at_address(tenant)
    |> Ash.Query.filter(id == ^user_id)
    |> Ash.Query.ensure_selected(Info.authentication_select_for_senders!(User))
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one()
  end

  defp at_address(email, tenant) do
    User
    |> Ash.Query.new()
    |> Ash.Query.set_context(%{private: %{ash_authentication?: true}})
    |> Ash.Query.for_read(:get_by_email, %{email: email}, tenant: tenant)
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
