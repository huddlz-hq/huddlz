defmodule Huddlz.Accounts.AccountLifecycleLock do
  @moduledoc """
  Coordinates changes to an account's access independently of profile writes.
  Shared transaction locks admit participants together. Suspension and deletion
  take the exclusive lock before changing access. Read the account after the
  lock is granted so a queued action sees the committed lifecycle decision.
  """
  use Ash.Resource.Change

  alias Huddlz.Repo

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(
      changeset,
      fn cs ->
        take(cs.data.id, :exclusive)
        cs
      end, prepend?: true)
  end

  @spec take(Ecto.UUID.t(), :shared | :exclusive) :: :ok
  def take(user_id, mode) do
    <<key::signed-64, _rest::binary>> = :crypto.hash(:sha256, Ecto.UUID.dump!(user_id))
    lock(key, mode)
    :ok
  end

  defp lock(key, :exclusive), do: Repo.query!("SELECT pg_advisory_xact_lock($1)", [key])
  defp lock(key, :shared), do: Repo.query!("SELECT pg_advisory_xact_lock_shared($1)", [key])
end
