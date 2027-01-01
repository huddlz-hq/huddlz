defmodule Huddlz.Accounts.AccountReport.ForgetHeldWords do
  @moduledoc """
  Deletes the words the rules check held once their report has expired, every day.
  The Privacy Policy says how long they're kept.
  """
  use Oban.Worker, queue: :default, max_attempts: 3

  alias Huddlz.Accounts.AccountReport

  require Ash.Query

  @impl true
  def perform(%Oban.Job{}) do
    AccountReport
    |> Ash.Query.filter(not is_nil(held_words) and expires_at <= now())
    |> Ash.bulk_destroy!(:forget, %{}, authorize?: false, strategy: :atomic, notify?: true)

    :ok
  end
end
