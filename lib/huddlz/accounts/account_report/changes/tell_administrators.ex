defmodule Huddlz.Accounts.AccountReport.Changes.TellAdministrators do
  @moduledoc "Queues the word to administrators along with the report it's about."
  use Ash.Resource.Change

  alias Huddlz.Accounts.AccountReport.TellAdministrators

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, report ->
      with {:ok, _job} <- %{report_id: report.id} |> TellAdministrators.new() |> Oban.insert(),
           do: {:ok, report}
    end)
  end
end
