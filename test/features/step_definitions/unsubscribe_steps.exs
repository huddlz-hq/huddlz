defmodule UnsubscribeSteps do
  use Cucumber.StepDefinition

  import PhoenixTest
  import ExUnit.Assertions
  import Huddlz.Generator
  import Huddlz.Test.Helpers.Authentication, only: [login: 2]
  require Ash.Query

  alias Huddlz.Accounts.User
  alias Huddlz.Notifications

  step "I visit the unsubscribe URL for trigger {string}",
       %{args: [trigger_str]} = context do
    user = context[:current_user] || raise "no current_user in context"
    trigger = String.to_existing_atom(trigger_str)
    token = Notifications.unsubscribe_token(user, trigger)

    session = context[:session] || context[:conn]
    session = visit(session, "/unsubscribe/#{token}")

    {:ok, Map.merge(context, %{session: session, conn: session})}
  end

  step "I visit the unsubscribe URL for trigger {string} on a device where I'm signed out",
       %{args: [trigger], current_user: user} = context do
    token = Notifications.unsubscribe_token(user, String.to_existing_atom(trigger))
    session = Phoenix.ConnTest.build_conn() |> visit("/unsubscribe/#{token}")

    {:ok, Map.merge(context, %{session: session, conn: session})}
  end

  step "I visit the unsubscribe URL for trigger {string} on a device where someone else is signed in",
       %{args: [trigger], current_user: user} = context do
    token = Notifications.unsubscribe_token(user, String.to_existing_atom(trigger))

    session =
      Phoenix.ConnTest.build_conn()
      |> login(generate(user(role: :user)))
      |> visit("/unsubscribe/#{token}")

    {:ok, Map.merge(context, %{session: session, conn: session})}
  end

  step "I confirm the unsubscribe", context do
    session = context[:session] || context[:conn]
    session = click_button(session, "Unsubscribe")

    {:ok, Map.merge(context, %{session: session, conn: session})}
  end

  step "I unsubscribe from {string} through an email, elsewhere",
       %{args: [trigger], current_user: user} = context do
    token = Notifications.unsubscribe_token(user, String.to_existing_atom(trigger))
    Phoenix.ConnTest.build_conn() |> visit("/unsubscribe/#{token}") |> click_button("Unsubscribe")
    context
  end

  step "the user {string} should have trigger {string} disabled",
       %{args: [email, trigger_str]} = context do
    [user] =
      User
      |> Ash.Query.filter(email == ^email)
      |> Ash.read!(authorize?: false)

    assert user.notification_preferences[trigger_str] == false,
           "expected #{email} to have #{trigger_str} disabled, got: " <>
             inspect(user.notification_preferences)

    {:ok, context}
  end

  step "the user {string} should not have trigger {string} disabled",
       %{args: [email, trigger_str]} = context do
    [user] =
      User
      |> Ash.Query.filter(email == ^email)
      |> Ash.read!(authorize?: false)

    refute user.notification_preferences[trigger_str] == false,
           "expected #{email} not to have #{trigger_str} disabled, got: " <>
             inspect(user.notification_preferences)

    {:ok, context}
  end
end
