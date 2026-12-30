defmodule Huddlz.Accounts.AccountLifecycleLock do
  @moduledoc """
  Coordinates changes to an account's access independently of profile writes.
  Shared transaction locks admit participants together. Suspension and deletion
  take the exclusive lock before changing access. Read the account after the
  lock is granted so a queued action sees the committed lifecycle decision.

  Options: `:participants`, the arguments, attributes or `:actor` naming the accounts;
  `:exclusive?`, for the account being changed; and `:refuse_suspended?`, for what a
  participant can't do once suspended.
  """
  use Ash.Resource.Change

  alias Huddlz.Accounts.User
  alias Huddlz.Repo

  require Ash.Query

  @impl true
  def change(changeset, opts, _context) do
    Ash.Changeset.before_action(changeset, &coordinate(&1, opts), prepend?: true)
  end

  defp coordinate(cs, opts) do
    participants =
      opts
      |> Keyword.get(:participants, [])
      |> Enum.map(&participant_id(cs, &1))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    locks = Enum.map(participants, &{&1, :shared})
    locks = if opts[:exclusive?], do: [{cs.data.id, :exclusive} | locks], else: locks
    take_in_order(locks)
    check_participants(cs, participants, opts[:refuse_suspended?] || false)
  end

  defp participant_id(cs, :actor), do: get_in(cs.context, [:private, :actor, Access.key(:id)])

  defp participant_id(cs, field),
    do: Ash.Changeset.get_argument(cs, field) || Ash.Changeset.get_attribute(cs, field)

  defp check_participants(cs, [], _refuse_suspended?), do: cs

  defp check_participants(cs, ids, refuse_suspended?) do
    count =
      User
      |> Ash.Query.filter(id in ^ids and is_nil(deleted_at))
      |> Ash.Query.filter(not (^refuse_suspended?) or is_nil(suspended_at))
      |> Ash.count!(authorize?: false)

    if count == length(ids), do: cs, else: Ash.Changeset.add_error(cs, "Account unavailable")
  end

  defp take_in_order(locks) do
    locks
    |> Enum.map(fn {id, mode} -> {key(id), mode} end)
    |> Enum.sort()
    # :exclusive sorts before :shared when two participants use the same key.
    |> Enum.uniq_by(&elem(&1, 0))
    |> Enum.each(fn {key, mode} -> lock(key, mode) end)
  end

  @spec take(Ecto.UUID.t(), :shared | :exclusive) :: :ok
  def take(user_id, mode) do
    lock(key(user_id), mode)
    :ok
  end

  @doc """
  The account as it is now, held until the transaction is over. What a person's words
  depend on changes one at a time this way: the account, the agreement and the reports
  that carry them.
  """
  @spec hold(Ecto.UUID.t()) :: User.t()
  def hold(user_id) do
    take(user_id, :shared)
    Ash.get!(User, user_id, lock: "FOR NO KEY UPDATE", authorize?: false)
  end

  defp key(user_id) do
    <<key::signed-64, _rest::binary>> = :crypto.hash(:sha256, Ecto.UUID.dump!(user_id))
    key
  end

  defp lock(key, :exclusive), do: Repo.query!("SELECT pg_advisory_xact_lock($1)", [key])
  defp lock(key, :shared), do: Repo.query!("SELECT pg_advisory_xact_lock_shared($1)", [key])
end
