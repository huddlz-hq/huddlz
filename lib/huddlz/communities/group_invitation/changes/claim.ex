defmodule Huddlz.Communities.GroupInvitation.Changes.Claim do
  @moduledoc false
  use Ash.Resource.Change

  alias Huddlz.Communities.GroupInvitation.Changes.BindRecipient
  alias Huddlz.Communities.GroupInvitation.Checks.EmailRecipient

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      if EmailRecipient.match?(actor, %{subject: changeset}, []) do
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
      %{confirmed_at: %DateTime{}} = account ->
        BindRecipient.deliver(changeset, account)

      _unconfirmed ->
        changeset
    end
  end
end
