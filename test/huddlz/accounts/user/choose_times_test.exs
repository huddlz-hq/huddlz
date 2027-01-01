defmodule Huddlz.Accounts.User.ChooseTimesTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Accounts

  setup do
    %{user: generate(user())}
  end

  test "everyone starts with a week before, then a day and an hour", %{user: user} do
    assert user.coming_up_times == [10_080]
    assert user.reminder_times == [1440, 60]
  end

  test "each list takes up to five different times, from 10 minutes to 4 weeks", %{user: user} do
    times = [40_320, 1440, 300, 60, 10]

    assert {:ok, %{reminder_times: ^times, coming_up_times: []}} =
             Accounts.choose_times(user, %{reminder_times: times, coming_up_times: []},
               actor: user
             )

    for {times, message} <- [
          {[9], "between 10 minutes and 4 weeks"},
          {[40_321], "between 10 minutes and 4 weeks"},
          {[60, 60], "already have that one"},
          {[60, 50, 40, 30, 20, 10], "up to 5"}
        ] do
      assert {:error, error} =
               Accounts.choose_times(user, %{reminder_times: times}, actor: user)

      assert Exception.message(error) =~ message
    end
  end

  test "people choose only their own", %{user: user} do
    assert {:error, %Ash.Error.Forbidden{}} =
             Accounts.choose_times(user, %{reminder_times: []}, actor: generate(user()))
  end
end
