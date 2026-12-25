defmodule Huddlz.Accounts.User.Validations.PushPreferences do
  @moduledoc "Push preferences hold only the triggers a person can switch, each on or off."
  use Ash.Resource.Validation

  alias Huddlz.Notifications.Triggers

  @impl true
  def validate(changeset, _opts, _context) do
    known_keys =
      [:on, :off] |> Triggers.by_push() |> Map.keys() |> Enum.map(&Triggers.preference_key/1)

    preferences = Ash.Changeset.get_argument(changeset, :preferences) || %{}

    if Enum.all?(preferences, fn {key, value} -> key in known_keys and is_boolean(value) end) do
      :ok
    else
      {:error,
       field: :preferences,
       message: "must contain only switchable push notification keys with boolean values"}
    end
  end
end
