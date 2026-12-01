defmodule Huddlz.Communities.GroupInvitation.Changes.BindRecipient do
  @moduledoc """
  Binds a current invitation after its address is proven. Callers hold the
  account, group and invitation locks. The group lock serializes binding
  with other invitations being issued or delivered for this group.
  """

  require Ash.Query

  alias Huddlz.Audit
  alias Huddlz.Communities
  alias Huddlz.Communities.GroupInvitation
  alias Huddlz.Communities.GroupInvitation.Changes.Announce

  def bind(changeset, account) do
    query =
      GroupInvitation
      |> Ash.Query.filter(
        group_id == ^changeset.data.group_id and invitee_id == ^account.id and status == :pending
      )
      |> Ash.Query.lock("FOR UPDATE")

    with {:ok, existing} <- Ash.read_one(query, authorize?: false),
         {:ok, resolved} <- resolve(changeset, account, existing) do
      resolved
    else
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  defp resolve(changeset, account, nil), do: {:ok, bind_and_announce(changeset, account)}

  defp resolve(changeset, account, existing) do
    opts = Audit.nested_opts(changeset)

    if DateTime.compare(existing.expires_at, DateTime.utc_now()) == :gt do
      with {:ok, _kept} <- keep_offer(existing, changeset.data, opts) do
        {:ok,
         Ash.Changeset.force_change_attributes(changeset, %{
           status: :revoked,
           responded_at: DateTime.utc_now()
         })}
      end
    else
      with {:ok, _expired} <- Communities.expire_group_invitation(existing, opts) do
        {:ok, bind_and_announce(changeset, account)}
      end
    end
  end

  # Keep the bound id so its inbox entry and review link still work.
  # The winning offer supplies its own inviter and deadline. In particular
  # a later member offer cannot extend an organizer grant.
  defp keep_offer(existing, incoming, opts) do
    if prefer?(incoming, existing) do
      Ash.update(
        existing,
        Map.take(incoming, [:role, :inviter_id, :expires_at]),
        Keyword.put(opts, :action, :retain_invitation_offer)
      )
    else
      {:ok, existing}
    end
  end

  defp prefer?(%{role: role, expires_at: incoming}, %{role: role, expires_at: existing}),
    do: DateTime.compare(incoming, existing) == :gt

  defp prefer?(incoming, _existing), do: incoming.role == :organizer

  defp bind_and_announce(changeset, account) do
    changeset
    |> Ash.Changeset.force_change_attribute(:invitee_id, account.id)
    |> Announce.mark()
  end
end
