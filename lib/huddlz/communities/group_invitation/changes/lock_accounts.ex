defmodule Huddlz.Communities.GroupInvitation.Changes.LockAccounts do
  @moduledoc """
  Locks the participating accounts before the group or invitation. An address
  change or account deletion must finish before we decide who owns the address.
  """
  use Ash.Resource.Change
  require Ash.Query
  alias Huddlz.Accounts
  alias Huddlz.Accounts.User

  @impl true
  def change(changeset, opts, %{actor: actor}) do
    Ash.Changeset.before_action(changeset, &lock(&1, actor, opts), prepend?: true)
  end

  defp lock(changeset, actor, opts) do
    email = Ash.Changeset.get_argument(changeset, :email)
    invitee_id = Ash.Changeset.get_argument(changeset, :invitee_id)
    # The original inviter is attribution on the retained offer, even after account closure.
    inviter_id = if opts[:include_inviter?], do: changeset.data.inviter_id

    with {:ok, id} <- recipient_id(email, invitee_id),
         participants = [actor && actor.id, id],
         {:ok, accounts} <- lock_accounts([inviter_id | participants]) do
      if Enum.any?(accounts, &(&1.id in participants and User.deleted?(&1))) do
        Ash.Changeset.add_error(changeset, "Account unavailable")
      else
        Ash.Changeset.set_context(changeset, %{invitation_accounts: accounts})
      end
    else
      {:error, reason} -> Ash.Changeset.add_error(changeset, reason)
    end
  end

  # A deletion changes the address. Keep the ID we saw so a wait on that
  # deletion cannot turn this request into a new, unbound email invitation.
  # ResolveRecipient checks the confirmed address again on the locked row.
  defp recipient_id(nil, id), do: {:ok, id}

  defp recipient_id(email, nil) do
    with {:ok, account} <-
           Accounts.get_by_email(email, authorize?: false, not_found_error?: false) do
      {:ok, account && account.id}
    end
  end

  defp lock_accounts(ids) do
    ids = Enum.reject(ids, &is_nil/1)

    User
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.sort(:id)
    |> Ash.Query.lock("FOR SHARE")
    |> Ash.read(authorize?: false)
  end
end
