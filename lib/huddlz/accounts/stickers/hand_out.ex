defmodule Huddlz.Accounts.Stickers.HandOut do
  @moduledoc """
  Gives everyone the stickers they earned since yesterday, and says so in the
  bell. Opening the Stickers page doesn't wait for this.
  """
  use Oban.Worker, queue: :default, max_attempts: 3

  alias Huddlz.Accounts.Stickers
  alias Huddlz.Accounts.Stickers.Words
  alias Huddlz.Accounts.User
  alias Huddlz.Notifications

  require Ash.Query

  @impl true
  def perform(%Oban.Job{}) do
    User
    |> Ash.Query.filter(not is_nil(confirmed_at) and is_nil(suspended_at) and is_nil(deleted_at))
    |> Ash.stream!(authorize?: false)
    |> Enum.each(&hand_out/1)
  end

  defp hand_out(user) do
    case Stickers.award(user, Stickers.moments(user)) do
      [] ->
        :ok

      new ->
        newest_first = Enum.sort_by(new, & &1.earned_at, {:desc, DateTime})
        payload = %{stickers: Enum.map(newest_first, &Words.name/1)}
        Notifications.deliver_to_inbox([user.id], :sticker_earned, payload)
    end
  end
end
