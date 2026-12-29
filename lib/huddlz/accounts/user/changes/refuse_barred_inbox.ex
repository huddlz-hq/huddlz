defmodule Huddlz.Accounts.User.Changes.RefuseBarredInbox do
  @moduledoc """
  Keeps a suspended person from coming back through the same inbox. An account
  takes part only once its address is confirmed (ADR-0006), so that is where the
  inbox is checked: by a confirmation link, a password reset link, or the last
  approval of an email change.

  Signing up or asking for a new address says nothing about a suspension, since
  anyone can do that with an address that is not theirs.

  Place it after the change that decides the address.
  """
  use Ash.Resource.Change

  alias Ash.Changeset
  alias Huddlz.Accounts.Mailbox
  alias Huddlz.Accounts.User.Errors.InboxBarred

  @impl true
  def change(changeset, _opts, _context) do
    Changeset.before_action(changeset, fn changeset ->
      if proves_inbox?(changeset) and Mailbox.barred?(Changeset.get_attribute(changeset, :email)),
        do: Changeset.add_error(changeset, InboxBarred.exception([])),
        else: changeset
    end)
  end

  # A password reset stamps `confirmed_at` again on an account that already
  # proved its inbox, and that account keeps its access.
  defp proves_inbox?(changeset) do
    Changeset.changing_attribute?(changeset, :confirmed_at) and
      (is_nil(changeset.data.confirmed_at) or Changeset.changing_attribute?(changeset, :email))
  end
end
