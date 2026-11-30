defmodule Huddlz.Accounts.User.Changes.RevalidateResetLink do
  @moduledoc """
  Checks a password reset link again once the account's row is locked.

  The link is validated when the action is built, before any lock is held.
  An email change that completes in between revokes the link, and the new
  password would still be written by a link that no longer stands. Issuing a
  link and completing an email change both hold the account's row lock, so
  the answer read under that lock is the one that counts.

  Place it after `get_and_lock(:for_update)`.
  """
  use Ash.Resource.Change

  alias Ash.Error.Changes.InvalidArgument
  alias AshAuthentication.Jwt

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      token = Ash.Changeset.get_argument(changeset, :reset_token)

      case Jwt.verify(token, changeset.resource) do
        {:ok, _claims, _resource} ->
          changeset

        _revoked ->
          # The answer the strategy's own validation gives for a dead link.
          Ash.Changeset.add_error(
            changeset,
            InvalidArgument.exception(field: :reset_token, message: "is not valid")
          )
      end
    end)
  end
end
