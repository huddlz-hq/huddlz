defmodule Huddlz.Communities.GroupInvitation.ConfirmedRecipientWorker do
  @moduledoc "Makes pending email invitations available after email ownership is confirmed."
  use Oban.Worker, queue: :notifications, max_attempts: 5, unique: [period: 60]

  require Ash.Query

  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.GroupInvitation
  alias Huddlz.Communities.GroupInvitation.Changes.NotifyInvitee
  alias Huddlz.Communities.GroupInvitation.EmailToken
  alias Huddlz.Notifications.Notification

  @impl true
  def perform(%Oban.Job{args: %{"user_id" => id, "email" => email}}) do
    case Ash.get(User, id, authorize?: false, not_found_error?: false) do
      {:ok, %User{confirmed_at: %DateTime{}} = user} ->
        if Ash.CiString.compare(user.email, email) == :eq,
          do: receive_invitations(user, email),
          else: :ok

      {:ok, _unconfirmed_or_missing} ->
        :ok

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp receive_invitations(user, email) do
    with :ok <- claim_invitations(user, email) do
      announce_opened_invitations(user)
    end
  end

  defp claim_invitations(user, email) do
    GroupInvitation
    |> Ash.Query.filter(
      email == ^email and is_nil(invitee_id) and status == :pending and expires_at > now()
    )
    |> Ash.Query.sort(inserted_at: :asc)
    |> Ash.read(authorize?: false)
    |> case do
      # One invitation's failure must not hold back the others. The first
      # failure is still returned, so the job retries what remains.
      {:ok, invitations} -> Enum.reduce(invitations, :ok, &claim_next(&1, &2, user))
      {:error, reason} -> {:error, reason}
    end
  end

  defp claim_next(invitation, :ok, user), do: claim(invitation, user)

  defp claim_next(invitation, {:error, _reason} = failed, user) do
    claim(invitation, user)
    failed
  end

  @doc """
  Binds a pending email invitation to `user`, whose confirmation proves
  ownership of the invited address. Reuses the locked claim action and its
  one-time notification path.

  An invitation that can no longer be claimed, for instance because its
  group was archived, is left as it is and reported as `:ok`.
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
      {:error, %Ash.Error.Invalid{}} -> :ok
      {:error, %Ash.Error.Forbidden{}} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  # An account that opened an emailed invitation before confirming was told
  # nothing in the app. Tell it now, once: an invitation already in its inbox
  # is skipped, so a retry or a later password reset announces nothing twice.
  defp announce_opened_invitations(user) do
    with {:ok, invitations} <- pending_invitations(user),
         {:ok, announced} <- announced_invitation_ids(user) do
      invitations
      |> Enum.reject(&MapSet.member?(announced, &1.id))
      |> Enum.each(&NotifyInvitee.notify(&1, %{"opened_from_email" => true}))
    end
  end

  defp pending_invitations(user) do
    GroupInvitation
    |> Ash.Query.filter(invitee_id == ^user.id and status == :pending and expires_at > now())
    |> Ash.read(authorize?: false)
  end

  defp announced_invitation_ids(user) do
    Notification
    |> Ash.Query.filter(user_id == ^user.id and trigger == "group_invitation")
    |> Ash.read(authorize?: false)
    |> case do
      {:ok, notifications} -> {:ok, MapSet.new(notifications, & &1.payload["invitation_id"])}
      {:error, reason} -> {:error, reason}
    end
  end
end
