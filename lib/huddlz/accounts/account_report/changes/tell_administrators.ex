defmodule Huddlz.Accounts.AccountReport.Changes.TellAdministrators do
  @moduledoc """
  Tells every administrator that words were held. The notice says what they were
  taken for and leads to the report; the words themselves stay there.
  """
  use Ash.Resource.Change

  alias Huddlz.Accounts
  alias Huddlz.Notifications

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, report ->
      staff = Accounts.list_administrators!(authorize?: false)
      payload = %{"report_id" => report.id, "held_as" => report.held_as}

      with :ok <- Notifications.deliver_many(Enum.map(staff, & &1.id), :words_held, payload),
           do: {:ok, report}
    end)
  end
end
