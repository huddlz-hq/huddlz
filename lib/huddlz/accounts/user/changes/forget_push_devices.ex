defmodule Huddlz.Accounts.User.Changes.ForgetPushDevices do
  @moduledoc """
  Whatever signs a person out everywhere also stops pushes to their phones.

  A new password, a suspension and an account deletion each revoke every
  session. A phone left on the account would keep showing its notifications
  to whoever holds it, so the phones are forgotten in the same transaction.
  One the person signs in on again registers itself again.
  """

  use Ash.Resource.Change

  alias Huddlz.Notifications

  @ends_sessions [:hashed_password, :suspended_at, :deleted_at]

  # Checked once the action has run: the password hash is written in a
  # `before_action` hook, after a `where` condition would have looked.
  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn changeset, user ->
      if Enum.any?(@ends_sessions, &Ash.Changeset.changing_attribute?(changeset, &1)) do
        :ok = Notifications.forget_push_devices(user.id)
      end

      {:ok, user}
    end)
  end

  @impl true
  def atomic(changeset, opts, context), do: {:ok, change(changeset, opts, context)}
end
