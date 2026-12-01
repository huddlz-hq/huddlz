defmodule Huddlz.Communities.GroupInvitation.ConfirmedRecipientWorker do
  @moduledoc "Brings pending invitations to an account after email ownership is confirmed."
  use Oban.Worker, queue: :notifications, max_attempts: 5, unique: [period: 60]

  require Ash.Query

  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.GroupInvitation

  @impl true
  def perform(%Oban.Job{args: %{"user_id" => id, "email" => email}}) do
    case Ash.get(User, id, authorize?: false, not_found_error?: false) do
      {:ok, %User{confirmed_at: %DateTime{}} = user} ->
        if Ash.CiString.compare(user.email, email) == :eq,
          do: deliver_invitations(user, email),
          else: :ok

      {:ok, _unconfirmed_or_missing} ->
        :ok

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Invitations still waiting on the address, and invitations the account
  # opened from their email before it confirmed and so has not been told about.
  defp deliver_invitations(user, email) do
    GroupInvitation
    |> Ash.Query.filter(
      status == :pending and expires_at > now() and
        ((is_nil(invitee_id) and email == ^email) or
           (invitee_id == ^user.id and is_nil(announced_at)))
    )
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read(authorize?: false)
    |> case do
      # Each invitation is attempted whatever happens to the others. A failure
      # is returned afterwards, so the job retries what remains.
      {:ok, invitations} ->
        invitations |> Enum.map(&deliver(&1, user)) |> Enum.find(:ok, &(&1 != :ok))

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc """
  Brings one pending invitation to `user`, whose confirmation proves ownership
  of the invited address: binds it and tells the account, in one transaction.

  An invitation that cannot reach the account, for instance because its group
  was archived, is left as it is and is `:ok`. Any error is a failure that may
  pass, for the calling job to retry.
  """
  def deliver(invitation, %User{confirmed_at: %DateTime{}} = user) do
    case Communities.deliver_group_invitation_to_account(invitation,
           actor: user,
           context: %{
             paper_trail_metadata: %{automatic?: true},
             shared: %{audit_system_action?: true}
           }
         ) do
      {:ok, _invitation} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end
end
