defmodule RulesCheckAgreementSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import PhoenixTest

  alias Huddlz.Accounts
  alias Huddlz.Accounts.User

  step "{string} has agreed to have their words checked", %{args: [email]} = context do
    user = find_user(email)
    Accounts.agree_to_rules_check!(user, actor: user)
    context
  end

  step "{string} takes their agreement back in another session", %{args: [email]} = context do
    user = find_user(email)
    Accounts.withdraw_rules_check_agreement!(user, actor: user)
    context
  end

  step "I'm told who reads my words and what they keep", context do
    context.session
    |> assert_has("*", text: "your words go to an AI service first")
    |> assert_has("*", text: "Not your name, email or account")
    |> assert_has("*", text: "up to 30 days")
    |> assert_has("*", text: "approved people working for the AI company")
    |> assert_has("*", text: "huddlz staff look at it")
    |> assert_has("*", text: "Our Privacy Policy says which AI company we use")

    context
  end

  step "they no longer agree to have their words checked", context do
    user = Ash.get!(User, context.deleted_user_id, action: :read_for_others, authorize?: false)
    refute User.agreed_to_rules_check?(user)
    context
  end

  defp find_user(email), do: Accounts.get_by_email!(email, authorize?: false)
end
