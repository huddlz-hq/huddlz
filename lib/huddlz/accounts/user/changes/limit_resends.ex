defmodule Huddlz.Accounts.User.Changes.LimitResends do
  @moduledoc """
  Reserve a resend before the delivery transaction. The account row serializes
  requests across nodes, and a failed delivery still counts as a request.
  """
  use Ash.Resource.Change

  alias Huddlz.Accounts.User.Errors.ResendLimited

  @minute :timer.minutes(1)
  @hour :timer.hours(1)

  @impl true
  def change(changeset, _opts, context) do
    if Huddlz.RateLimit.enabled?() do
      Ash.Changeset.before_transaction(changeset, &reserve_for_account(&1, context))
    else
      changeset
    end
  end

  defp reserve_for_account(changeset, context) do
    opts = Ash.Scope.to_opts(context, action: :record_confirmation_resend)

    case Ash.update(changeset.data, %{}, opts) do
      {:ok, _user} -> changeset
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  # Runs after get_and_lock, inside the reservation's transaction.
  def record(changeset) do
    case reserve(changeset.data.confirmation_resends, System.system_time(:millisecond)) do
      {:ok, history} ->
        Ash.Changeset.force_change_attribute(changeset, :confirmation_resends, history)

      {:error, error} ->
        Ash.Changeset.add_error(changeset, error)
    end
  end

  @doc false
  def reserve(history, now) do
    recent = Enum.filter(history, &(&1 > now - @hour))

    case recent do
      [latest, _, _, _, oldest] when oldest + @hour >= latest + @minute ->
        {:error,
         ResendLimited.exception(window: :hour, limit: 5, retry_after_ms: oldest + @hour - now)}

      [latest | _] when latest + @minute > now ->
        {:error,
         ResendLimited.exception(
           window: :minute,
           limit: 1,
           retry_after_ms: latest + @minute - now
         )}

      _ ->
        {:ok, [now | recent]}
    end
  end
end
