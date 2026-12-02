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

  def deliver(changeset, account) do
    case Communities.get_group_member(changeset.data.group_id, account.id,
           authorize?: false,
           not_found_error?: false
         ) do
      {:ok, nil} ->
        bind_or_announce(changeset, account)

      {:ok, %{role: :member}} when changeset.data.role == :organizer ->
        bind_or_announce(changeset, account)

      # Bound, like a combined invitation, so the person's own email link
      # still finds it and explains why there is nothing to accept.
      {:ok, _membership} ->
        changeset
        |> Ash.Changeset.force_change_attribute(:invitee_id, account.id)
        |> retire(:already_member)

      {:error, error} ->
        Ash.Changeset.add_error(changeset, error)
    end
  end

  defp bind_or_announce(%{data: %{invitee_id: id}} = changeset, %{id: id}),
    do: Announce.mark(changeset)

  defp bind_or_announce(changeset, account) do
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
      with {:ok, kept} <- keep_offer(existing, changeset.data, opts),
           :ok <- Announce.role_change(existing, kept) do
        {:ok,
         changeset
         |> Ash.Changeset.force_change_attribute(:invitee_id, account.id)
         |> retire(:superseded)}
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

  defp retire(changeset, status) do
    Ash.Changeset.force_change_attributes(changeset, %{
      status: status,
      responded_at: DateTime.utc_now()
    })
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
