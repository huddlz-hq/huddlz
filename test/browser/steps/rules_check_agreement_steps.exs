defmodule BrowserRulesCheckAgreementSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Huddlz.Generator
  import Huddlz.Test.BrowserHelpers
  import Huddlz.Test.Helpers.RulesCheck
  import PhoenixTest

  alias Huddlz.Accounts
  alias Huddlz.Accounts.User

  step "I agreed to have my words checked and have my profile open in a browser", context do
    writer = agreed(generate(user()))

    conn =
      context.conn
      |> sign_in(writer)
      |> visit("/profile")
      |> assert_has("body .phx-connected")
      |> assert_has("h1", text: "Profile")

    Map.merge(context, %{conn: conn, writer: writer})
  end

  step "I take my agreement back on another device", context do
    Accounts.withdraw_rules_check_agreement!(context.writer, actor: context.writer)
    context
  end

  step "I no longer agree to have my words checked", context do
    refute User.agreed_to_rules_check?(Accounts.get_user!(context.writer.id, authorize?: false))
    context
  end
end
