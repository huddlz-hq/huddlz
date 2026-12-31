defmodule Huddlz.Accounts.User.Changes.Suspend do
  @moduledoc """
  Everything a suspension sets in motion once the account is marked.

  Inside the transaction: every stored token is revoked, so existing
  sessions and bearer tokens die with the row; API keys are destroyed, so
  a later restoration cannot revive them; upcoming RSVP and waitlist
  spots are released, with the ordinary waitlist rules filling any seat
  that opens; and every open report about the account is handled. After the transaction commits: one plain notice goes to the
  person; `Huddlz.Accounts.SuspensionEvents` tells open pages to sign out.

  Everything a nested write records is attributed to the administrator
  through `Huddlz.Audit.nested_opts/2`.
  """

  use Ash.Resource.Change

  alias Huddlz.Accounts
  alias Huddlz.Accounts.{Credentials, User}
  alias Huddlz.Communities.ReleaseSpots
  alias Huddlz.Notifications

  require Logger

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.after_action(&cut_access/2)
    |> Ash.Changeset.after_transaction(&notify/2)
  end

  defp cut_access(changeset, %User{} = user) do
    opts = Huddlz.Audit.nested_opts(changeset)

    Credentials.revoke_tokens(user)
    Credentials.destroy_api_keys(user, opts)
    ReleaseSpots.release_upcoming(user, opts)

    false
    |> Accounts.query_to_list_account_reports(%{reported_user_id: user.id})
    |> Accounts.mark_report_handled!(opts)

    {:ok, user}
  end

  defp notify(_changeset, {:ok, %User{} = user}) do
    case Notifications.deliver(user, :account_suspended) do
      {:ok, _job} -> :ok
      {:error, reason} -> Logger.error("Failed to enqueue suspension notice: #{inspect(reason)}")
    end

    {:ok, user}
  end

  defp notify(_changeset, result), do: result
end
