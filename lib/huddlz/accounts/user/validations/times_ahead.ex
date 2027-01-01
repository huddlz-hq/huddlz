defmodule Huddlz.Accounts.User.Validations.TimesAhead do
  @moduledoc "Up to five different times ahead of a huddl, in minutes, each one a person can choose."
  use Ash.Resource.Validation

  import Huddlz.Notifications.Triggers, only: [is_time_ahead: 1]

  @most 5

  @doc "How many times a person can have."
  def most, do: @most

  @impl true
  def validate(changeset, [attribute: attribute], _context) do
    times = Ash.Changeset.get_attribute(changeset, attribute)

    cond do
      not Enum.all?(times, &is_time_ahead/1) ->
        {:error,
         field: attribute, message: "Choose a time between 10 minutes and 4 weeks before."}

      Enum.uniq(times) != times ->
        {:error, field: attribute, message: "You already have that one."}

      length(times) > @most ->
        {:error, field: attribute, message: "You can have up to #{@most}."}

      true ->
        :ok
    end
  end
end
