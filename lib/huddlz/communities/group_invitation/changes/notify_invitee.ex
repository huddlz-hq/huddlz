defmodule Huddlz.Communities.GroupInvitation.Changes.NotifyInvitee do
  @moduledoc """
  Tells the bound account about its invitation, once its address is confirmed.

  An account that opens an emailed invitation before confirming is told
  nothing here; `ConfirmedRecipientWorker` announces it on confirmation.
  """

  use Ash.Resource.Change

  alias Huddlz.Notifications

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_transaction(changeset, fn
      _changeset, {:ok, %{invitee_id: nil} = invitation} ->
        {:ok, invitation}

      _changeset, {:ok, invitation} ->
        notify(invitation)
        {:ok, invitation}

      _changeset, result ->
        result
    end)
  end

  @doc """
  Notifies the invitation's account when its address is confirmed. `details`
  is merged into the notification payload.
  """
  def notify(invitation, details \\ %{}) do
    invitation = Ash.load!(invitation, [:group, :invitee, :inviter], authorize?: false)
    deliver(invitation, details)
  end

  defp deliver(%{invitee: %{confirmed_at: nil}}, _details), do: {:ok, :skipped}

  defp deliver(invitation, details) do
    Notifications.deliver(
      invitation.invitee,
      :group_invitation,
      Map.merge(details, %{
        "invitation_id" => invitation.id,
        "group_name" => to_string(invitation.group.name),
        "inviter_id" => invitation.inviter_id,
        "inviter_name" => invitation.inviter.display_name,
        "role" => Atom.to_string(invitation.role)
      })
    )
  end
end
