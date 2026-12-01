defmodule Huddlz.Communities.GroupInvitation.Changes.LockAccounts do
  @moduledoc """
  Locks the participating accounts before the group or invitation. An address
  change or account deletion must finish before we decide who owns the address.
  """
  use Ash.Resource.Change
  require Ash.Query
  alias Huddlz.Accounts.User

  @impl true
  def change(changeset, opts, %{actor: actor}) do
    Ash.Changeset.before_action(changeset, &lock(&1, actor, opts), prepend?: true)
  end

  defp lock(changeset, actor, opts) do
    # Resolving a duplicate can carry its inviter onto the bound invitation.
    inviter_id = if opts[:include_inviter?], do: changeset.data.inviter_id

    ids =
      Enum.reject(
        [actor && actor.id, Ash.Changeset.get_argument(changeset, :invitee_id), inviter_id],
        &is_nil/1
      )

    emails = List.wrap(Ash.Changeset.get_argument(changeset, :email))

    User
    |> Ash.Query.filter(id in ^ids or email in ^emails)
    |> Ash.Query.sort(:id)
    |> Ash.Query.lock("FOR SHARE")
    |> Ash.read(authorize?: false)
    |> case do
      {:ok, accounts} -> Ash.Changeset.set_context(changeset, %{invitation_accounts: accounts})
      {:error, reason} -> Ash.Changeset.add_error(changeset, reason)
    end
  end
end
