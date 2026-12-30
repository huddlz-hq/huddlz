defmodule Huddlz.Accounts.AccountReport.TellAdministrators do
  @moduledoc """
  Tells every administrator that words were held. The notice says what they were
  taken for and leads to the report; the words themselves stay there.

  It's queued along with the report and tries again until it has told them all, so
  trouble telling them never costs the report.
  """
  use Oban.Worker, queue: :notifications

  alias Huddlz.Accounts
  alias Huddlz.Accounts.AccountReport
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Notification

  @impl true
  def perform(%Oban.Job{args: %{"report_id" => id}}) do
    case Ash.get!(AccountReport, id, authorize?: false, not_found_error?: false) do
      %{handled_at: nil} = report -> tell(report)
      _handled_or_gone -> :ok
    end
  end

  defp tell(report) do
    staff = Accounts.list_administrators!(authorize?: false)
    payload = %{"report_id" => report.id, "held_as" => report.held_as}

    with {:ok, :ok} <- Ash.transact(Notification, fn -> tell_each(staff, payload) end),
         do: Enum.each(staff, &Notifications.unread_count_changed(&1.id))
  end

  defp tell_each(staff, payload) do
    Enum.reduce_while(staff, :ok, fn person, :ok ->
      case Notifications.deliver_in_transaction(person, :words_held, payload) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end
end
