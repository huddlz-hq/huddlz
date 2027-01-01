defmodule Huddlz.Accounts.User.Validations.NotificationPreferences do
  @moduledoc false
  use Ash.Resource.Validation

  alias Huddlz.Notifications.Triggers

  @impl true
  def validate(changeset, _opts, _context) do
    preferences = Ash.Changeset.get_argument(changeset, :preferences)

    if Enum.all?(preferences, fn {key, value} -> known?(key) and is_boolean(value) end) do
      :ok
    else
      {:error,
       field: :preferences,
       message: "must contain only known notification preference keys with boolean values"}
    end
  end

  defp known?(key), do: match?({:ok, _trigger}, Triggers.from_key(to_string(key)))
end
