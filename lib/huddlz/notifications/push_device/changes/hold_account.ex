defmodule Huddlz.Notifications.PushDevice.Changes.HoldAccount do
  @moduledoc """
  Registers a phone only while the session it is signed in with still stands.

  A new password, a suspension or a deletion can commit after the request was
  signed in and before the phone is saved, and would then find no phone to
  forget. So the account is locked and read again first: whichever comes
  second sees what the other did. Holding the account also makes a person's
  phones register one at a time, which `KeepRecent` counts on.
  """

  use Ash.Resource.Change

  alias Huddlz.Accounts.User

  require Ash.Query

  @impl true
  def change(changeset, _opts, %{actor: %User{} = actor}) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      if still_signed_in?(actor),
        do: changeset,
        else: Ash.Changeset.add_error(changeset, "Sign in again to turn on notifications")
    end)
  end

  # Without a person signed in, the policies turn the request away.
  def change(changeset, _opts, _context), do: changeset

  defp still_signed_in?(%User{id: id, hashed_password: password}) do
    account =
      User
      |> Ash.Query.filter(id == ^id and is_nil(deleted_at) and is_nil(suspended_at))
      |> Ash.Query.select([:id, :hashed_password])
      |> Ash.Query.lock(:for_update)
      |> Ash.read_one!(authorize?: false)

    match?(%User{hashed_password: ^password}, account)
  end
end
