defmodule Huddlz.Communities.GroupInvitation.Changes.Claim do
  @moduledoc false
  use Ash.Resource.Change

  alias Huddlz.Communities.GroupInvitation
  alias Huddlz.Communities.GroupInvitation.Changes.Announce
  alias Huddlz.Communities.GroupInvitation.Checks.EmailRecipient

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      # LockPending holds the row lock. Recheck identity against persisted data
      # so simultaneous visits cannot rebind the invitation or notify twice.
      invitation = Ash.get!(GroupInvitation, changeset.data.id, authorize?: false)

      if EmailRecipient.match?(actor, %{subject: %{changeset | data: invitation}}, []) do
        changeset
        |> Ash.Changeset.force_change_attribute(:link_opened_at, DateTime.utc_now())
        |> bind_when_confirmed(actor)
      else
        Ash.Changeset.add_error(changeset, field: :token, message: "invitation is unavailable")
      end
    end)
  end

  defp bind_when_confirmed(changeset, actor) do
    case Enum.find(changeset.context.invitation_accounts, &(&1.id == actor.id)) do
      %{confirmed_at: %DateTime{}} ->
        changeset
        |> Ash.Changeset.force_change_attribute(:invitee_id, actor.id)
        |> Announce.mark()

      _unconfirmed ->
        changeset
    end
  end
end
