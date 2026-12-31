defmodule Huddlz.Accounts.User.Changes.NotifyPasswordChanged do
  @moduledoc """
  Tells someone their password was changed (A3, `password_changed`), whether
  they knew the old one or followed a reset link. A notice that can't be queued
  is logged and never undoes the change.
  """

  use Ash.Resource.Change

  require Logger

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, user ->
      with {:error, reason} <- Huddlz.Notifications.deliver(user, :password_changed) do
        Logger.error("Failed to enqueue password-changed notification: #{inspect(reason)}")
      end

      {:ok, user}
    end)
  end
end
