defmodule Huddlz.Notifications.PushSettings.Actions.Update do
  @moduledoc false
  use Ash.Resource.Actions.Implementation

  alias Huddlz.Accounts
  alias Huddlz.Notifications.PushSettings.Actions.Get

  @impl true
  def run(input, _opts, context) do
    with {:ok, user} <- Accounts.get_current_user(scope: context),
         {:ok, user} <-
           Accounts.update_push_preferences(user, input.arguments.preferences, scope: context) do
      {:ok, Get.settings(user)}
    end
  end
end
