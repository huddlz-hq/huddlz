defmodule Huddlz.Accounts.AccountReport.Changes.TellAdministrators do
  @moduledoc """
  Tells every administrator that words were held. The notice says what they were
  taken for and leads to the report; the words themselves stay there. It goes out
  once the report is saved, so the words are held even when nobody can be told.
  """
  use Ash.Resource.Change

  alias Huddlz.Accounts
  alias Huddlz.Notifications

  require Logger

  @impl true
  def change(changeset, _opts, _context),
    do: Ash.Changeset.after_transaction(changeset, &tell/2)

  defp tell(_changeset, {:ok, report}) do
    staff = Enum.map(Accounts.list_administrators!(authorize?: false), & &1.id)
    payload = %{"report_id" => report.id, "held_as" => report.held_as}

    with {:error, reason} <- Notifications.deliver_many(staff, :words_held, payload),
         do: Logger.error("Failed to tell administrators of held words: #{inspect(reason)}")

    {:ok, report}
  end

  defp tell(_changeset, result), do: result
end
