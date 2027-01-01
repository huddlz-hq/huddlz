defmodule LiveAccountSteps do
  @moduledoc "What someone does in another tab while they have a page open."
  use Cucumber.StepDefinition

  import Huddlz.Test.Helpers.Authentication, only: [confirm_address: 1, login: 2]
  import PhoenixTest

  alias Huddlz.Communities.GroupLocation

  require Ash.Query

  step "I change my display name to {string} in another tab", %{args: [name]} = context do
    context
    |> other_tab("/profile")
    |> fill_in("Display name", with: name, exact: false)
    |> click_button("Save changes")

    context
  end

  step "I turn off {string} in another tab", %{args: [label]} = context do
    context |> other_tab("/profile/notifications") |> uncheck(label)
    context
  end

  step "I add a reminder {string} before a huddl in another tab", %{args: [time]} = context do
    context
    |> other_tab("/profile/notifications")
    |> click_button("Add a reminder")
    |> click_button(time)

    context
  end

  step "I revoke the key {string} in another tab", %{args: [name]} = context do
    context
    |> other_tab("/profile/api-keys")
    |> assert_has("*", text: name)
    |> click_button("Revoke")
    |> click_button("#revoke-api-key-confirm", "Revoke")

    context
  end

  step "I follow the link in my confirmation email in another tab", context do
    :ok = confirm_address(context.current_user)
    context
  end

  step "I look through the saved locations", context do
    context.session.view
    |> Phoenix.LiveViewTest.element("#saved-location-picker-input")
    |> Phoenix.LiveViewTest.render_focus()

    context
  end

  step "I can choose the saved location {string}", %{args: [name]} = context do
    session = click_button(context.session, "#saved-location-picker-listbox button", name)
    Map.merge(context, %{session: session, conn: session})
  end

  step "the saved location {string} is renamed to {string}",
       %{args: [name, new_name]} = context do
    GroupLocation
    |> Ash.Query.filter(name == ^name)
    |> Ash.read_one!(authorize?: false)
    |> Ash.Changeset.for_update(:update, %{name: new_name}, actor: context.current_user)
    |> Ash.update!()

    context
  end

  defp other_tab(context, path),
    do: Phoenix.ConnTest.build_conn() |> login(context.current_user) |> visit(path)
end
