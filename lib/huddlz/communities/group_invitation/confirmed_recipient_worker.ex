defmodule Huddlz.Communities.GroupInvitation.ConfirmedRecipientWorker do
  @moduledoc "Makes pending email invitations available after email ownership is confirmed."
  use Oban.Worker, queue: :notifications, max_attempts: 5, unique: [period: 60]

  require Ash.Query

  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.GroupInvitation
  alias Huddlz.Communities.GroupInvitation.EmailToken

  @impl true
  def perform(%Oban.Job{args: %{"user_id" => id, "email" => email}}) do
    case Ash.get(User, id, authorize?: false, not_found_error?: false) do
      {:ok, %User{confirmed_at: %DateTime{}} = user} ->
        if Ash.CiString.compare(user.email, email) == :eq,
          do: claim_invitations(user, email),
          else: :ok

      {:ok, _unconfirmed_or_missing} ->
        :ok

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp claim_invitations(user, email) do
    GroupInvitation
    |> Ash.Query.filter(
      email == ^email and is_nil(invitee_id) and status == :pending and expires_at > now()
    )
    |> Ash.read(authorize?: false)
    |> case do
      {:ok, invitations} ->
        Enum.reduce_while(invitations, :ok, &claim_next(&1, &2, user))

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp claim_next(invitation, :ok, user) do
    case claim(invitation, user) do
      :ok -> {:cont, :ok}
      {:error, reason} -> {:halt, {:error, reason}}
    end
  end

  @doc """
  Binds a pending email invitation to `user`, whose confirmation proves
  ownership of the invited address. Reuses the locked claim action and its
  one-time notification path.
  """
  def claim(invitation, %User{confirmed_at: %DateTime{}} = user) do
    case Communities.open_email_group_invitation(EmailToken.sign(invitation),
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
