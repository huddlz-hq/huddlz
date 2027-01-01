defmodule Huddlz.Notifications.PushSettings.Actions.Get do
  @moduledoc false
  use Ash.Resource.Actions.Implementation

  alias Huddlz.Accounts
  alias Huddlz.Accounts.User
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Triggers

  @impl true
  def run(_input, _opts, context) do
    with {:ok, user} <- Accounts.get_current_user(scope: context), do: {:ok, settings(user)}
  end

  def settings(user) do
    %{
      switches:
        for {trigger, item} <- items(user, [:on, :off]) do
          Map.put(item, :enabled, Notifications.push_preference_for(user, trigger))
        end,
      always_sent: for({_trigger, item} <- items(user, [:always]), do: item)
    }
  end

  defp items(user, modes) do
    modes
    |> Triggers.by_push()
    |> Enum.filter(fn {trigger, _entry} ->
      User.admin?(user) or not Triggers.for_staff?(trigger)
    end)
    |> Enum.flat_map(fn {trigger, _entry} -> Triggers.chosen(trigger, user) end)
    |> Enum.map(&{&1, %{key: Triggers.preference_key(&1), label: Triggers.fetch!(&1).label}})
    |> Enum.sort_by(fn {_trigger, item} -> item.label end)
  end
end
