defmodule Huddlz.Communities.Huddl.Changes.SpotLocks do
  @moduledoc """
  The rows a person's RSVP or waitlist place is decided on, locked in the
  order every other change takes them: the person's account, the group
  (`RequireActiveGroup`), their membership, then the huddl.

  The policy that allowed the spot ran before any of these were held, and
  each can end in the meantime:

    * the account, when it is suspended or deleted. Both write to the
      account's row before they release the person's spots, and a share
      lock on it waits for that write and is waited for by it. Taking it
      here first means one waits for the other with nothing else held. Rows
      that only point at the account are not held up by either.
    * the membership, when the person leaves or is removed. Ending it deletes
      the row, which waits for a key-share lock on it and is waited for by
      one. A spot taken first is committed before the membership can go, and
      is then found and released; a spot attempted second finds no membership.

  A huddl open to everyone needs no membership, so none is locked for it.
  """

  alias Huddlz.Accounts.User
  alias Huddlz.Communities.GroupMember
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.Changes.LockedHuddl

  require Ash.Query

  @doc """
  Holds the person's account for the rest of the transaction. Run it ahead of
  every other lock: `prepend?: true` on a change listed after
  `RequireActiveGroup`.
  """
  @spec account(Ash.Changeset.t(), Ecto.UUID.t()) :: Ash.Changeset.t()
  def account(changeset, user_id) do
    User
    |> Ash.Query.filter(id == ^user_id)
    |> Ash.Query.select([:id, :deleted_at, :suspended_at])
    |> Ash.Query.lock("FOR SHARE")
    |> Ash.read_one(authorize?: false)
    |> case do
      {:ok, %User{deleted_at: nil, suspended_at: nil}} -> changeset
      {:ok, _closed_or_gone} -> LockedHuddl.add_read_error(changeset, {:ok, nil})
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  @doc """
  Like `LockedHuddl.fetch_open/2`, for taking a spot: `{:ok, nil}` when the
  huddl is not open to this person as things stand under the locks.
  """
  @spec huddl(Ecto.UUID.t(), Ecto.UUID.t(), term()) ::
          {:ok, Huddl.t() | nil} | {:error, Ash.Error.t()}
  def huddl(huddl_id, user_id, load \\ []) do
    # The group's row is already locked, and a huddl is opened or closed to
    # non-members only under that lock, so this unlocked read stays true.
    with {:ok, %Huddl{} = unlocked} <- unlocked(huddl_id),
         {:ok, :open} <- membership(unlocked, user_id) do
      LockedHuddl.fetch_open(huddl_id, load)
    end
  end

  defp unlocked(huddl_id) do
    Huddl
    |> Ash.Query.for_read(:get_for_mutation, %{id: huddl_id})
    |> Ash.Query.load(:group)
    |> Ash.read_one(authorize?: false)
  end

  defp membership(%Huddl{is_private: false, group: %{is_public: true}}, _user_id),
    do: {:ok, :open}

  defp membership(%Huddl{group_id: group_id}, user_id) do
    GroupMember
    |> Ash.Query.filter(group_id == ^group_id and user_id == ^user_id)
    |> Ash.Query.select(:id)
    |> Ash.Query.lock("FOR KEY SHARE")
    |> Ash.read_one(authorize?: false)
    |> case do
      {:ok, %GroupMember{}} -> {:ok, :open}
      other -> other
    end
  end
end
