defmodule Huddlz.Accounts.RulesCheckAgreementTest do
  use Huddlz.DataCase, async: true

  import Huddlz.Generator

  alias Huddlz.Accounts
  alias Huddlz.Accounts.User

  test "people agree for themselves, and nobody else does, administrators included" do
    person = generate(user())
    admin = generate(user(role: :admin))

    for someone_else <- [admin, generate(user()), nil] do
      assert {:error, %Ash.Error.Forbidden{}} =
               Accounts.agree_to_rules_check(person, actor: someone_else)

      assert {:error, %Ash.Error.Forbidden{}} =
               Accounts.withdraw_rules_check_agreement(person, actor: someone_else)
    end

    for myself <- [person, admin] do
      agreed = Accounts.agree_to_rules_check!(myself, actor: myself)
      assert User.agreed_to_rules_check?(agreed)

      taken_back = Accounts.withdraw_rules_check_agreement!(agreed, actor: agreed)
      refute User.agreed_to_rules_check?(taken_back)
    end
  end

  # `person` is who they were before they agreed, as on a page left open.
  test "an agreement can be taken back from a page left open" do
    person = generate(user())
    Accounts.agree_to_rules_check!(person, actor: person)
    Accounts.withdraw_rules_check_agreement!(person, actor: person)

    refute person.id |> Accounts.get_user!(authorize?: false) |> User.agreed_to_rules_check?()
  end
end
