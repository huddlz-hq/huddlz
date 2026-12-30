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

  # In these, `person` is who they were before they agreed, as on a page left open.
  describe "from a page left open" do
    setup do
      person =
        Ash.Seed.update!(generate(user()), %{
          hashed_password: Bcrypt.hash_pwd_salt("Password123!")
        })

      Accounts.agree_to_rules_check!(person, actor: person)
      %{person: person}
    end

    test "taking the agreement back takes it back", %{person: person} do
      Accounts.withdraw_rules_check_agreement!(person, actor: person)
      refute agreed?(person)
    end

    test "deleting the account takes the agreement along, for good", %{person: person} do
      Accounts.delete_account!(person, "Password123!", actor: person)
      refute agreed?(person)

      assert {:error, _gone} = Accounts.agree_to_rules_check(person, actor: person)
      refute agreed?(person)
    end
  end

  defp agreed?(person),
    do: person.id |> Accounts.get_user!(authorize?: false) |> User.agreed_to_rules_check?()
end
