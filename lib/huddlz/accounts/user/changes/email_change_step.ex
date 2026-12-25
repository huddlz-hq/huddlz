defmodule Huddlz.Accounts.User.Changes.EmailChangeStep do
  @moduledoc """
  One step of an email change: `:request`, `:resend`, `:cancel`, `:report`
  or `:approve`. Place it after `get_and_lock(:for_update)`, since every
  step decides from the locked account.
  """
  use Ash.Resource.Change

  require Ash.Query
  require Logger

  alias Ash.Changeset
  alias Huddlz.Accounts.EmailChange
  alias Huddlz.Accounts.PasswordReset
  alias Huddlz.Accounts.User
  alias Huddlz.Accounts.User.Changes.QueueConfirmedInvitations

  @impl true
  def change(changeset, [step: step], _context) do
    changeset
    |> Changeset.before_action(&take(step, &1, &1.data))
    |> follow_up(step)
  end

  defp take(:request, changeset, user) do
    email = Changeset.get_argument(changeset, :email)

    cond do
      Ash.CiString.compare(email, user.email) == :eq ->
        refuse(changeset, :email, "Enter a different email address.")

      Ash.exists?(Ash.Query.filter(User, email == ^email), authorize?: false) ->
        refuse(changeset, :email, "has already been taken")

      true ->
        put_pending(changeset, %{
          "id" => Ash.UUID.generate(),
          "old_email" => to_string(user.email),
          "new_email" => to_string(email),
          "expires_at" => System.system_time(:second) + 3 * 24 * 60 * 60,
          "old_approved" => false,
          "new_approved" => false
        })
    end
  end

  defp take(:resend, changeset, user) do
    now = System.system_time(:second)
    recent = Enum.filter(user.email_change_resends, &(&1 > now - 3600))

    cond do
      not (EmailChange.active?(user.pending_email_change) and requested?(changeset, user)) ->
        refuse(
          changeset,
          :request_id,
          "This request has expired or is no longer pending. Request a new email change."
        )

      length(recent) >= 5 or Enum.any?(recent, &(&1 > now - 60)) ->
        refuse(
          changeset,
          :request_id,
          "Wait a minute between resends; at most five are allowed per hour."
        )

      true ->
        Changeset.force_change_attribute(changeset, :email_change_resends, [now | recent])
    end
  end

  defp take(:cancel, changeset, user) do
    if requested?(changeset, user),
      do: put_pending(changeset, nil),
      else: refuse(changeset, :request_id, "This email-change request is no longer pending.")
  end

  defp take(:report, changeset, user) do
    case pending_for_token(changeset, user) do
      {:ok, _pending, _side} -> put_pending(changeset, nil)
      :error -> refuse(changeset, :token, "This request is no longer pending.")
    end
  end

  defp take(:approve, changeset, user) do
    current_email = to_string(user.email)

    case pending_for_token(changeset, user) do
      {:ok, %{"old_email" => ^current_email} = pending, side} ->
        approve(changeset, Map.put(pending, side <> "_approved", true))

      _ ->
        refuse(changeset, :token, "This approval link is invalid, expired, or already used.")
    end
  end

  defp approve(changeset, %{"old_approved" => true, "new_approved" => true} = pending) do
    # The users' unique_email database index arbitrates competing completions.
    changeset
    |> Changeset.force_change_attribute(:email, pending["new_email"])
    |> Changeset.force_change_attribute(:confirmed_at, DateTime.utc_now())
    |> put_pending(nil)
  end

  defp approve(changeset, pending), do: put_pending(changeset, pending)

  defp follow_up(changeset, step) when step in [:request, :resend] do
    Changeset.after_action(changeset, fn _changeset, user ->
      with :ok <- EmailChange.enqueue(user), do: {:ok, user}
    end)
  end

  defp follow_up(changeset, :approve),
    do: Changeset.after_action(changeset, &leave_original_address/2)

  defp follow_up(changeset, :report) do
    Changeset.after_transaction(changeset, fn _changeset, result ->
      with {:ok, user} <- result do
        Logger.warning(
          "Unexpected email-change request reported and cancelled for account #{user.id}"
        )
      end

      result
    end)
  end

  defp follow_up(changeset, :cancel), do: changeset

  defp leave_original_address(%{data: %{email: email}}, %{email: email} = user), do: {:ok, user}

  # A reset link names the account, not the inbox it was mailed to, so the
  # ones already sent to the original address are revoked with the move.
  defp leave_original_address(_changeset, user) do
    with :ok <- PasswordReset.revoke_links(user), do: QueueConfirmedInvitations.queue(user)
  end

  defp requested?(changeset, user) do
    request_id = Changeset.get_argument(changeset, :request_id)
    match?(%{"id" => ^request_id}, user.pending_email_change)
  end

  defp pending_for_token(changeset, user),
    do: EmailChange.pending(Changeset.get_argument(changeset, :token), user)

  defp put_pending(changeset, pending),
    do: Changeset.force_change_attribute(changeset, :pending_email_change, pending)

  defp refuse(changeset, field, message),
    do: Changeset.add_error(changeset, field: field, message: message)
end
