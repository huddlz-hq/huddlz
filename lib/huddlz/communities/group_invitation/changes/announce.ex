defmodule Huddlz.Communities.GroupInvitation.Changes.Announce do
  @moduledoc """
  Tells the bound account about its invitation in the app, exactly once.

  `announced_at` is saved in the same transaction that writes the inbox row
  and queues the email, so retried or overlapping work cannot tell the account
  twice and a failure leaves nothing half done. The email is left out when
  the account opened the link emailed to its address (`link_opened_at`): that
  inbox already holds an invitation email.
  """

  use Ash.Resource.Change

  alias Huddlz.Notifications

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.before_action(&mark_when_bound_at_creation/1)
    |> Ash.Changeset.after_action(&tell/2)
    |> Ash.Changeset.after_transaction(&refresh_unread_count/2)
  end

  @doc "Has this action tell the account, which happens as the action saves."
  def mark(changeset),
    do: Ash.Changeset.force_change_attribute(changeset, :announced_at, DateTime.utc_now())

  # Only an account with a confirmed address is bound when invited.
  defp mark_when_bound_at_creation(%{action_type: :create} = changeset) do
    if Ash.Changeset.get_attribute(changeset, :invitee_id), do: mark(changeset), else: changeset
  end

  defp mark_when_bound_at_creation(changeset), do: changeset

  defp tell(changeset, invitation) do
    if Ash.Changeset.changing_attribute?(changeset, :announced_at) do
      with :ok <- deliver(invitation, %{}, is_nil(invitation.link_opened_at)) do
        {:ok, invitation}
      end
    else
      {:ok, invitation}
    end
  end

  # A recipient who has already heard about the member offer gets one inbox
  # update. An unannounced offer still gets its normal initial announcement.
  def role_change(%{role: :member, announced_at: %DateTime{}}, %{role: :organizer} = invitation),
    do: deliver(invitation, %{"previous_role" => "member"}, false)

  def role_change(_previous, _kept), do: :ok

  defp deliver(invitation, details, email?) do
    with {:ok, loaded} <- Ash.load(invitation, [:group, :invitee, :inviter], authorize?: false) do
      payload = %{
        "invitation_id" => loaded.id,
        "group_name" => to_string(loaded.group.name),
        "inviter_id" => loaded.inviter_id,
        "inviter_name" => loaded.inviter.display_name,
        "role" => Atom.to_string(loaded.role)
      }

      Notifications.deliver_in_transaction(
        loaded.invitee,
        :group_invitation,
        Map.merge(payload, details),
        email?: email?
      )
    end
  end

  defp refresh_unread_count(_changeset, {:ok, %{invitee_id: invitee_id}} = result)
       when not is_nil(invitee_id) do
    Notifications.unread_count_changed(invitee_id)
    result
  end

  defp refresh_unread_count(_changeset, result), do: result
end
