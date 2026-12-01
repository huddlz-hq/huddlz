defmodule Huddlz.Admin.Impersonation.Expire do
  @moduledoc "Close abandoned viewings once either sign-in has ended."
  use Oban.Worker, queue: :default, max_attempts: 3

  alias Huddlz.Admin.Impersonation

  @impl true
  def perform(%Oban.Job{}), do: Impersonation.close_expired!()
end
