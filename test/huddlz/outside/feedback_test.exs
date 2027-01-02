defmodule Huddlz.Outside.FeedbackTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Accounts
  alias Huddlz.Outside

  setup do
    %{person: generate(user())}
  end

  test "an answer is for its author and huddlz staff", %{person: person} do
    %{id: id} = Outside.give_feedback!(true, "More benches", actor: person)

    assert [%{id: ^id}] = Outside.list_feedback!(actor: person)
    assert [%{id: ^id}] = Outside.list_feedback!(actor: generate(user(role: :admin)))
    assert [] = Outside.list_feedback!(actor: generate(user()))
    assert [] = Outside.list_feedback!()
  end

  test "nobody deletes an answer on its own", %{person: person} do
    answer = Outside.give_feedback!(true, "More benches", actor: person)

    for actor <- [person, generate(user()), generate(user(role: :admin))] do
      assert {:error, %Ash.Error.Forbidden{}} = Ash.destroy(answer, actor: actor)
    end
  end

  test "the last answer counts", %{person: person} do
    Outside.give_feedback!(true, nil, actor: person)
    Outside.give_feedback!(false, "Too slow", actor: person)

    assert [%{likes: false, words: "Too slow"}] = Outside.list_feedback!(actor: person)
  end

  test "nobody answers without an account" do
    assert {:error, _} = Outside.give_feedback(true)
    assert [] = Outside.list_feedback!(authorize?: false)
  end

  test "deleting the account deletes the answer" do
    person =
      generate(user_with_password())
      |> Ash.Seed.update!(%{confirmed_at: DateTime.utc_now()})

    Outside.give_feedback!(true, "More benches", actor: person)

    Accounts.delete_account!(person, "Password123!", actor: person)

    assert [] = Outside.list_feedback!(authorize?: false)
  end
end
