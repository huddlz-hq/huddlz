defmodule Huddlz.Notifications.PushDevice.Changes.HoldAccount do
  @moduledoc """
  Registers a phone only while the session it is signed in with still stands.

  A new password, a suspension or a deletion ends every session, and can
  commit after the request was signed in and before the phone is saved. It
  would then find no phone to forget. Each of them holds the account until its
  sessions are ended, so the account is held here too before the session is
  looked up again: whichever comes second sees what the other did.

  Holding the account also makes a person's phones register one at a time,
  which `KeepRecent` counts on.
  """

  use Ash.Resource.Change

  alias Huddlz.Accounts.{Token, User}

  require Ash.Query

  @impl true
  def change(changeset, _opts, %{actor: %User{} = actor}) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      hold(actor)

      if still_signed_in?(actor),
        do: changeset,
        else: Ash.Changeset.add_error(changeset, "Sign in again to turn on notifications")
    end)
  end

  # Without a person signed in, the policies turn the request away.
  def change(changeset, _opts, _context), do: changeset

  defp hold(%User{id: id}) do
    User
    |> Ash.Query.filter(id == ^id)
    |> Ash.Query.select([:id])
    |> Ash.Query.lock(:for_update)
    |> Ash.read_one!(authorize?: false)
  end

  # The session is named by the router. The account as loaded says nothing: it
  # may have been read after the change that ended the session.
  defp still_signed_in?(%User{__metadata__: %{session_id: jti}}) do
    Token
    |> Ash.Query.for_read(:get_token, %{jti: jti, purpose: "user"})
    |> Ash.exists?(authorize?: false)
  end

  defp still_signed_in?(_actor), do: false
end
