defmodule Huddlz.Communities.GroupInvitation.Changes.DeliverToAccount do
  @moduledoc """
  Brings a pending invitation to the actor's account: binds it when it was
  sent to the address the account has confirmed, and has the account told
  when it has not been.

  Everything is decided from the locked rows, so the two workers can call
  this in any order and any number of times. An invitation that cannot reach
  the account (answered, expired, its group archived, sent to another address
  or bound to another account) is left exactly as it is instead of being
  refused. Callers can therefore treat every error as a failure worth
  retrying.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Huddlz.Accounts.User
  alias Huddlz.Communities.Group
  alias Huddlz.Communities.GroupInvitation
  alias Huddlz.Communities.GroupInvitation.Changes.Announce

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    changeset
    |> Ash.Changeset.set_context(%{skip_version_when_unchanged?: true})
    |> Ash.Changeset.before_action(&deliver(&1, actor))
  end

  # The group is locked before the invitation, the order every other
  # invitation action takes them in. The account comes first of all, under
  # a share lock that also stabilizes its confirmed address: deleting
  # an account locks the account and then destroys its invitations, so taking
  # the invitation first and the account last would set the two against each
  # other. A share lock still lets memberships and RSVPs for the account
  # proceed.
  defp deliver(changeset, actor) do
    groups = Ash.Query.for_read(Group, :read_with_archived, %{}, authorize?: false)

    with {:ok, account} <- lock(User, actor.id, "FOR SHARE"),
         {:ok, group} <- lock(groups, changeset.data.group_id, "FOR NO KEY UPDATE"),
         {:ok, invitation} <- lock(GroupInvitation, changeset.data.id) do
      changeset = %{changeset | data: invitation}

      if reachable?(invitation, group, account),
        do: changeset |> bind(account) |> announce(account),
        else: changeset
    else
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  defp lock(query, id, strength \\ "FOR UPDATE") do
    query
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.lock(strength)
    |> Ash.read_one(authorize?: false, not_found_error?: true)
  end

  defp reachable?(%{status: :pending, expires_at: expires_at}, group, %User{confirmed_at: at})
       when not is_nil(at),
       do: Group.active?(group) and DateTime.compare(expires_at, DateTime.utc_now()) == :gt

  defp reachable?(_invitation, _group, _account), do: false

  defp bind(%{data: %{invitee_id: nil, email: email}} = changeset, account) do
    if Ash.CiString.compare(email, account.email) == :eq,
      do: Ash.Changeset.force_change_attribute(changeset, :invitee_id, account.id),
      else: changeset
  end

  defp bind(changeset, _account), do: changeset

  defp announce(%{data: %{announced_at: nil}} = changeset, %User{id: id}) do
    if Ash.Changeset.get_attribute(changeset, :invitee_id) == id,
      do: Announce.mark(changeset),
      else: changeset
  end

  defp announce(changeset, _account), do: changeset
end
