defmodule Huddlz.Accounts.User.Validations.PushPreferences do
  @moduledoc "Push preferences hold only the triggers a person can switch, each on or off."
  use Ash.Resource.Validation

  alias Huddlz.Notifications.Triggers

  @impl true
  def validate(changeset, _opts, _context) do
    preferences = Ash.Changeset.get_argument(changeset, :preferences) || %{}

    if Enum.all?(preferences, fn {key, value} -> switchable?(key) and is_boolean(value) end) do
      :ok
    else
      {:error,
       field: :preferences,
       message: "must contain only switchable push notification keys with boolean values"}
    end
  end

  defp switchable?(key) do
    case Triggers.from_key(to_string(key)) do
      {:ok, trigger} -> Triggers.push(trigger) in [:on, :off]
      :error -> false
    end
  end
end
