defmodule Huddlz.Accounts.OutsideFeedbackTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Accounts

  setup do
    %{person: generate(user())}
  end

  test "an answer is for its author and huddlz staff", %{person: person} do
    %{id: id} = Accounts.give_outside_feedback!(true, "More benches", actor: person)

    assert [%{id: ^id}] = Accounts.list_outside_feedback!(actor: person)
    assert [%{id: ^id}] = Accounts.list_outside_feedback!(actor: generate(user(role: :admin)))
    assert [] = Accounts.list_outside_feedback!(actor: generate(user()))
    assert [] = Accounts.list_outside_feedback!()
  end

  test "nobody deletes an answer on its own", %{person: person} do
    answer = Accounts.give_outside_feedback!(true, "More benches", actor: person)

    for actor <- [person, generate(user()), generate(user(role: :admin))] do
      assert {:error, %Ash.Error.Forbidden{}} = Ash.destroy(answer, actor: actor)
    end
  end

  test "the last answer counts", %{person: person} do
    Accounts.give_outside_feedback!(true, nil, actor: person)
    Accounts.give_outside_feedback!(false, "Too slow", actor: person)

    assert [%{likes: false, words: "Too slow"}] = Accounts.list_outside_feedback!(actor: person)
  end

  test "nobody answers without an account" do
    assert {:error, _} = Accounts.give_outside_feedback(true)
    assert [] = Accounts.list_outside_feedback!(authorize?: false)
  end

  test "deleting the account deletes the answer" do
    person =
      generate(user_with_password())
      |> Ash.Seed.update!(%{confirmed_at: DateTime.utc_now()})

    Accounts.give_outside_feedback!(true, "More benches", actor: person)

    Accounts.delete_account!(person, "Password123!", actor: person)

    assert [] = Accounts.list_outside_feedback!(authorize?: false)
  end
end
