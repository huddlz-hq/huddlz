defmodule Huddlz.Accounts.PasswordReset do
  @moduledoc """
  The password reset links behind an account.

  A link is the reset token the `:password` strategy checks, stored under
  its own purpose so an account's outstanding links can be told apart from
  its sessions. The token names the account, not the address it was mailed
  to, so a link has to be revoked when that address stops being the
  account's (`revoke_links/1`): otherwise whoever reads the old inbox could
  still set a new password. Changing or resetting the password revokes
  every stored token of the account, these links included. A link also
  names the address it was issued for, and is refused at any other
  (`for_current_address?/2`).

  Asking for a link (`request/2`) only queues a job. The job mints the link
  (`issue/3`), commits it, and then mails it, so a link that reaches an
  inbox always has a stored row an email change can revoke.

  A request that is waiting in the queue is a stored thing too: a ticket,
  kept with the account's tokens. It is not a token, since nothing is
  signed for it and nothing accepts it; it is there to be revoked. Whatever
  ends the account's tokens (a suspension, a new password, deleting the
  account) ends its waiting requests with the same statement, and an email
  change ends them with its links. The job mints only while its ticket
  still stands.
  """

  alias AshAuthentication.{Info, Jwt, Utils}
  alias Huddlz.Accounts.{PasswordResetDelivery, Token, User}

  require Ash.Query

  @purpose "password_reset"
  @request_purpose "password_reset_request"
  @address_claim "adr"

  # Seconds. A row is stored just after its token is signed, so the lifetime
  # on record is never longer than the token's; this is only a margin.
  @storage_slack 60

  @doc """
  Record that a reset link was asked for at an address. Nothing is minted
  or mailed here: when an account has the address, a ticket is stored for
  the request and a `Huddlz.Accounts.PasswordResetDelivery` job is queued
  with it, and the job does the rest.

  Both are written on the caller's connection, so they are part of whatever
  the caller is doing: if that work is rolled back they go with it and no
  mail is sent, and if it commits the job runs afterwards, in a transaction
  of its own.

  The account's row is locked while the ticket is stored, as it is for
  everything that revokes tickets. A suspension or an email change therefore
  either completes first, and the request is made of the account as it
  then is, or follows, and finds the ticket to revoke.

  Requests are not folded together: each one the rate limit lets through
  is one mail, as it was when the request mailed the link itself.
  """
  def request(email, opts \\ []) do
    Ash.transaction(User, fn ->
      with {:ok, %User{} = user} <- locked_account(email, opts[:tenant]),
           {:ok, ticket} <- store_ticket(user),
           {:ok, _job} <- Oban.insert(PasswordResetDelivery.new(job_args(user, ticket, opts))) do
        :ok
      else
        {:ok, nil} -> :ok
        {:error, error} -> Ash.DataLayer.rollback(User, error)
      end
    end)
    |> case do
      {:ok, :ok} -> :ok
      {:error, error} -> {:error, error}
    end
  end

  defp job_args(user, ticket, opts) do
    args = %{user_id: user.id, email: to_string(user.email), ticket: ticket}
    if tenant = opts[:tenant], do: Map.put(args, :tenant, tenant), else: args
  end

  # A request waits no longer than a link lasts.
  defp store_ticket(%User{} = user) do
    Token
    |> Ash.Changeset.for_create(
      :store_reset_request,
      %{
        jti: Ash.UUID.generate(),
        subject: AshAuthentication.user_to_subject(user),
        expires_at: DateTime.add(DateTime.utc_now(), reset_lifetime(), :second)
      },
      authorize?: false
    )
    |> Ash.create()
    |> case do
      {:ok, %{jti: ticket}} -> {:ok, ticket}
      {:error, error} -> {:error, error}
    end
  end

  @doc """
  Mint a reset link for a request, if the request still stands:
  `{:ok, {user, token}}`, or `{:ok, nil}` when it does not.

  A request stands while the account still has the address the link was
  asked for and the request's ticket is still stored, unrevoked and
  unexpired. Both are read under the account's row lock, which is held
  until the link is stored. An email change, a suspension, a new password
  and a deletion all take that lock before they revoke, so each either
  finishes first, and the request no longer stands, or waits and revokes
  this link with the rest.

  Options, all checked or done under that lock:

    * `ticket:` the request's ticket, as recorded on the job.
    * `previous_link:` the id of the link an earlier attempt of the same
      delivery stored. It is revoked, and only it: that attempt's mail may
      or may not have got through, and links other requests delivered are
      theirs.
    * `on_mint:` called with the new link's id before the commit, so the
      delivery can remember it for its next attempt.

  Only `Huddlz.Accounts.PasswordResetDelivery` calls this. The link must be
  committed before it is mailed, and a queued job is where that holds:
  nothing around it can still roll the stored row back.
  """
  def issue(user_id, email, opts \\ []) do
    Ash.transaction(User, fn ->
      with {:ok, %User{} = user} <- locked_account(user_id, email, opts[:tenant]),
           true <- ticket_stands?(user, opts[:ticket]),
           :ok <- revoke_stored(user, opts[:previous_link]),
           {:ok, token} <- mint(user),
           :ok <- note(token, opts[:on_mint]) do
        {user, token}
      else
        {:ok, nil} -> nil
        false -> nil
        {:error, error} -> Ash.DataLayer.rollback(User, error)
        :error -> Ash.DataLayer.rollback(User, :token_not_minted)
      end
    end)
  end

  @doc """
  Mark a request as answered, once its link has been mailed, so the same
  job run a second time mails nothing more.
  """
  def spend_request(%User{} = user, ticket), do: revoke_stored(user, ticket)

  defp ticket_stands?(%User{} = user, ticket) when is_binary(ticket) do
    Token
    |> Ash.Query.filter(
      jti == ^ticket and purpose == ^@request_purpose and expires_at > now() and
        subject == ^AshAuthentication.user_to_subject(user)
    )
    |> Ash.exists?(authorize?: false)
  end

  defp ticket_stands?(_user, _none), do: false

  defp note(_token, nil), do: :ok

  defp note(token, on_mint) do
    with {:ok, %{"jti" => jti}} <- Jwt.peek(token) do
      on_mint.(jti)
      :ok
    end
  end

  # The stored row itself becomes the revocation, keeping the expiry it was
  # stored with, so it is cleaned up when it would have expired anyway.
  defp revoke_stored(%User{} = user, jti) when is_binary(jti) do
    Token |> Ash.Query.filter(jti == ^jti) |> revoke(user)
  end

  defp revoke_stored(_user, _none), do: :ok

  defp locked_account(email, tenant) do
    email
    |> at_address(tenant)
    |> Ash.Query.select([:id, :email])
    |> Ash.Query.lock(:for_update)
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

    claims = %{
      "act" => resettable.password_reset_action_name,
      @address_claim => address_digest(user.email)
    }

    with {:ok, token, _claims} <-
           Jwt.token_for_user(user, claims,
             token_lifetime: resettable.token_lifetime,
             purpose: @purpose
           ) do
      {:ok, token}
    end
  end

  @doc """
  Whether a link with these claims is for the address the account has now.

  A link says which address it was issued for, and is good only while the
  account is still there. Revoking links when the address changes already
  covers that; this covers a change that revoked nothing, as one completed
  by a node still running the release before links were revoked does. A
  link without the claim was issued before links carried it, and is judged
  by its stored row alone.

  Read the account under its row lock when the answer is going to be acted
  on (`Huddlz.Accounts.User.Changes.RevalidateResetLink`).
  """
  def for_current_address?(%{@address_claim => issued_for}, %User{email: email}),
    do: issued_for == address_digest(email)

  def for_current_address?(_claims, %User{}), do: true

  # A digest, because the link is a URL: it ends up in browser history and
  # request logs, and anyone can read a token's claims.
  defp address_digest(email) do
    address = Ash.CiString.to_comparable_string(email)
    :sha256 |> :crypto.hash(address) |> Base.encode16(case: :lower) |> binary_part(0, 32)
  end

  @doc """
  Revoke every outstanding reset link of the account, and every request
  for one that is still waiting to be mailed.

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

    Token
    |> Ash.Query.filter(
      purpose in [^@purpose, ^@request_purpose] or
        (purpose == "user" and
           expires_at <= datetime_add(created_at, ^earlier_lifetime, :second))
    )
    |> revoke(user)
  end

  defp revoke(query, %User{} = user) do
    %{status: :success} =
      Ash.bulk_update(
        query,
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
