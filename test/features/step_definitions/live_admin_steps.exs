defmodule LiveAdminSteps do
  @moduledoc "What other people do while an administrator has an admin page open."
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import Huddlz.Test.Helpers.Authentication, only: [login: 2]
  import PhoenixTest

  alias AshAuthentication.AddOn.Confirmation
  alias Huddlz.Accounts
  alias Huddlz.Accounts.User

  step "{string} handles the reports about {string}", %{args: [admin, reported]} = context do
    reported = Accounts.get_by_email!(reported, authorize?: false)
    admin = Accounts.get_by_email!(admin, authorize?: false)

    Phoenix.ConnTest.build_conn()
    |> login(admin)
    |> visit("/admin/reports")
    |> click_button("#handle-#{reported.id}", "Mark handled")

    context
  end

  step "someone called {string} signs up", %{args: [name]} = context do
    generate(user_with_password(display_name: name))
    context
  end

  step "someone signs up and confirms their address", context do
    person = generate(user_with_password())
    strategy = AshAuthentication.Info.strategy!(User, :confirm_new_user)
    changeset = Ash.Changeset.for_update(person, :confirm, %{email: person.email})
    {:ok, token} = Confirmation.confirmation_token(strategy, changeset, person)
    {:ok, _} = AshAuthentication.Strategy.action(strategy, :confirm, %{"confirm" => token})
    context
  end
end
