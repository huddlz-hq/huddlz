defmodule Huddlz.Accounts.PasswordResetDelivery do
  @moduledoc """
  Mints the reset link a request asked for and mails it.

  The job's arguments say who asked and for which address (and the tenant,
  when the request had one); the link itself is never written to the job.
  Each attempt:

    1. takes the account's row lock and checks that the account still has
       the address. One that has moved to another address, or is gone, is
       mailed nothing;
    2. stores a new link and commits;
    3. hands the link to the sender the password strategy is configured
       with, along with that sender's options.

  The mail is sent only after the commit, and the commit is the job's own:
  the queue runs each job on a connection of its own, outside the request
  that asked, so no caller can undo the stored row once the link is out.
  An email change that completes later finds that row and revokes it.

  A send that fails is retried. The retry cannot mail the first link again,
  since it was not kept, so it mints another and revokes the account's
  outstanding ones as it does: whether or not the failed attempt's mail got
  through, one request leaves one working link.

  The request's action context is not carried over: it belongs to the
  request, which has ended by the time the mail is sent.
  """
  use Oban.Worker, queue: :notifications, max_attempts: 5

  alias AshAuthentication.Info
  alias Huddlz.Accounts.PasswordReset
  alias Huddlz.Accounts.User

  @impl true
  def perform(%Oban.Job{} = job), do: deliver(job, Info.strategy!(User, :password))

  @doc false
  def deliver(%Oban.Job{args: %{"user_id" => user_id, "email" => email} = args} = job, strategy) do
    tenant = args["tenant"]

    case PasswordReset.issue(user_id, email, tenant: tenant, replace_earlier?: job.attempt > 1) do
      {:ok, {%User{} = user, token}} -> send_link(strategy, user, token, tenant)
      {:ok, nil} -> :ok
      {:error, error} -> {:error, error}
    end
  end

  defp send_link(strategy, user, token, tenant) do
    {sender, send_opts} = strategy.resettable.sender

    case sender.send(user, token, Keyword.put(send_opts, :tenant, tenant)) do
      {:error, reason} -> {:error, reason}
      _sent -> :ok
    end
  end
end
