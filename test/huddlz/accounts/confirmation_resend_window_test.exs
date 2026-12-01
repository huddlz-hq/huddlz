defmodule Huddlz.Accounts.ConfirmationResendWindowTest do
  use ExUnit.Case, async: true

  alias Huddlz.Accounts.User.Changes.LimitResends
  alias Huddlz.Accounts.User.Errors.ResendLimited

  test "a request just before the clock minute uses the next full minute" do
    assert {:ok, history} = LimitResends.reserve([], 59_999)

    assert {:error, %ResendLimited{window: :minute, retry_after_ms: 59_998}} =
             LimitResends.reserve(history, 60_001)

    assert {:ok, [119_999, 59_999]} = LimitResends.reserve(history, 119_999)
  end

  test "the oldest of five requests opens a place exactly one hour later" do
    times = Enum.map(55..59, &:timer.minutes/1)

    history =
      Enum.reduce(times, [], fn time, history ->
        {:ok, history} = LimitResends.reserve(history, time)
        history
      end)

    assert {:error, %ResendLimited{window: :hour, retry_after_ms: overlap}} =
             LimitResends.reserve(history, :timer.minutes(59) + 1)

    assert overlap == :timer.minutes(56) - 1

    assert {:error, %ResendLimited{window: :hour, retry_after_ms: wait}} =
             LimitResends.reserve(history, :timer.hours(1))

    assert wait == :timer.minutes(55)
    assert {:ok, [_new | remaining]} = LimitResends.reserve(history, :timer.minutes(115))
    assert remaining == Enum.reverse(tl(times))
  end
end
