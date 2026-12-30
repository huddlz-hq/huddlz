defmodule Huddlz.Accounts.Mailbox.ForgetReleased do
  @moduledoc "Forgets, daily, the deleted accounts' inboxes that nothing holds any more."
  use Oban.Worker, queue: :default, max_attempts: 3

  alias Huddlz.Accounts.Mailbox

  @impl true
  def perform(%Oban.Job{}), do: Mailbox.forget_released()
end
