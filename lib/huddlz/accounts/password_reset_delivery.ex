defmodule Huddlz.Accounts.PasswordResetDelivery do
  @moduledoc """
  Mints the reset link a request asked for and mails it.

  The job's arguments say who asked, for which address, and which ticket
  the request stored (and the tenant, when the request had one); the link
  itself is never written to the job. Each attempt:

    1. takes the account's row lock and checks that the request still
       stands: the account still has the address, and the ticket has not
       been revoked. A suspension, a new password, a deletion or an email
       change in the meantime revokes it, and then nothing is mailed;
    2. stores a new link, notes its id on the job, and commits;
    3. hands the link to the sender the password strategy is configured
       with, along with that sender's options;
    4. marks the ticket as spent.

  The mail is sent only after the commit, and the commit is the job's own:
  the queue runs each job on a connection of its own, outside the request
  that asked, so no caller can undo the stored row once the link is out.
  An email change that completes later finds that row and revokes it.

  An interrupted attempt with a minted link leaves that link valid and avoids
  a second handoff. A send that reports failure is retried. The retry cannot mail the first link again,
  since it was not kept, so it mints another and revokes the one its own
  earlier attempt stored, by the id noted on the job: whether or not that
  attempt's mail got through, one request leaves one working link, and the
  links other requests delivered are left alone.

  Whatever goes wrong in an attempt is recorded as one fixed reason: an
  error returned, an exception, a throw or an exit, from storing the link
  or from sending it. The failure itself is not kept anywhere, since it can
  quote what it was given: a mailer's error can hold the message, and the
  message holds the link. The log line names only what kind of failure it
  was.

  The request's action context is not carried over: it belongs to the
  request, which has ended by the time the mail is sent.
  """
  use Oban.Worker, queue: :notifications, max_attempts: 5

  alias AshAuthentication.Info
  alias Huddlz.Accounts.PasswordReset
  alias Huddlz.Accounts.User
  alias Huddlz.JobRecovery

  require Logger

  @impl true
  def perform(%Oban.Job{} = job), do: deliver(job, Info.strategy!(User, :password))

  @doc false
  def deliver(%Oban.Job{} = job, strategy) do
    # Minting and remembering the link commit together. With no acknowledgement
    # the link may already be in the inbox. Preserve it for the recipient.
    if job.meta["link"] && JobRecovery.interrupted?(job),
      do: {:cancel, :mail_delivery_unconfirmed},
      else: attempt(job, strategy)
  rescue
    exception -> failed(exception.__struct__)
  catch
    kind, _reason -> failed(kind)
  end

  defp attempt(%Oban.Job{args: %{"user_id" => user_id, "email" => email} = args} = job, strategy) do
    tenant = args["tenant"]

    opts = [
      tenant: tenant,
      ticket: args["ticket"],
      previous_link: job.meta["link"],
      on_mint: &remember(job, &1)
    ]

    case PasswordReset.issue(user_id, email, opts) do
      {:ok, {%User{} = user, token}} ->
        with :ok <- send_link(strategy, user, token, tenant) do
          spend(user, args["ticket"])
        end

      {:ok, nil} ->
        :ok

      {:error, _error} ->
        failed(:not_issued)
    end
  end

  # Runs inside the transaction that stores the link, so the job knows the
  # link exactly when the link exists.
  defp remember(%Oban.Job{id: id}, jti) do
    Huddlz.Repo.query!(
      "UPDATE oban_jobs SET meta = jsonb_set(meta, '{link}', to_jsonb($2::text)) WHERE id = $1",
      [id, jti]
    )
  end

  defp send_link(strategy, user, token, tenant) do
    {sender, send_opts} = strategy.resettable.sender

    case sender.send(user, token, Keyword.put(send_opts, :tenant, tenant)) do
      {:error, _reason} -> failed(:refused)
      _sent -> :ok
    end
  end

  # The mail is out, so the delivery is done whether or not this works:
  # failing here would only mail a second link.
  defp spend(user, ticket) do
    PasswordReset.spend_request(user, ticket)
  rescue
    exception -> unspent(exception.__struct__)
  catch
    kind, _reason -> unspent(kind)
  end

  defp unspent(kind) do
    Logger.warning("A mailed password reset request was not marked as spent (#{inspect(kind)})")
    :ok
  end

  # The one thing recorded about a failed attempt, and the one line logged.
  # `kind` is an exception's module, `:throw`, `:exit`, or a word of ours:
  # never the reason itself, which can hold the link or the whole message.
  defp failed(kind) do
    Logger.warning("A password reset email was not sent (#{inspect(kind)}); it will be retried")
    {:error, :reset_mail_not_sent}
  end
end
