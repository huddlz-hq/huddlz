defmodule Huddlz.Communities.GroupInvitation.OpenEmailInvitation do
  @moduledoc false
  use Ash.Resource.Actions.Implementation

  alias Huddlz.Communities
  alias Huddlz.Communities.GroupInvitation
  alias Huddlz.Communities.GroupInvitation.Checks.EmailRecipient
  alias Huddlz.Communities.GroupInvitation.EmailToken

  @impl true
  def run(input, _opts, %{actor: actor}) do
    with {:ok, id} <- EmailToken.verify(input.arguments.token),
         {:ok, invitation} <- Ash.get(GroupInvitation, id, authorize?: false) do
      open(invitation, input.arguments.token, actor, input.context)
    else
      _ -> {:error, "That invitation isn't available."}
    end
  end

  defp open(%{invitee_id: nil} = invitation, token, actor, context) do
    closed? =
      invitation.status != :pending or
        DateTime.compare(invitation.expires_at, DateTime.utc_now()) != :gt

    if invitation.link_opened_at && closed? do
      # Confirmation may return the person to a link that expired while they
      # were away. They can still see the outcome without claiming it.
      if EmailRecipient.owns_address?(actor, invitation.email),
        do: {:ok, invitation},
        else: {:error, "That invitation isn't available."}
    else
      claim(invitation, token, actor, context)
    end
  end

  defp open(%{invitee_id: id} = invitation, _token, %{id: id}, _context), do: {:ok, invitation}

  defp open(_invitation, _token, _actor, _context),
    do: {:error, "That invitation isn't available."}

  defp claim(invitation, token, actor, context) do
    changeset =
      Ash.Changeset.for_update(invitation, :claim, %{token: token},
        actor: actor,
        context: context
      )

    with {:error, _reason} = error <- Ash.update(changeset) do
      # Delivery can bind the invitation while the claim waits for the group.
      case Communities.get_group_invitation_for_actor(invitation.id, actor: actor) do
        {:ok, %GroupInvitation{} = bound} -> {:ok, bound}
        _ -> error
      end
    end
  end
end
