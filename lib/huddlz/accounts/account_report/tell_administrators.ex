defmodule Huddlz.Accounts.AccountReport.TellAdministrators do
  @moduledoc """
  Tells every administrator that words were held. The notice says what they were
  taken for and leads to the report; the words themselves stay there.

  It's queued along with the report and tries again when it fails, so trouble telling
  them never costs the report. Nobody is told twice, however often it runs.
  """
  use Oban.Worker, queue: :notifications

  alias Huddlz.Accounts
  alias Huddlz.Accounts.AccountReport
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Notification

  require Ash.Query

  @impl true
  def perform(%Oban.Job{args: %{"report_id" => id}}) do
    with {:ok, told} <-
           Ash.transact([AccountReport, Notification], fn -> id |> hold() |> tell() end),
         do: Enum.each(told, &Notifications.unread_count_changed(&1.id))
  end

  # Held until everyone is told, so two runs can't both find someone who hasn't been.
  defp hold(id) do
    Ash.get!(AccountReport, id,
      lock: "FOR UPDATE",
      authorize?: false,
      not_found_error?: false
    )
  end

  defp tell(%{handled_at: nil} = report) do
    payload = %{"report_id" => report.id, "held_as" => report.held_as}
    staff = not_yet_told(report)

    with :ok <- tell_each(staff, payload), do: staff
  end

  defp tell(_handled_or_gone), do: []

  defp not_yet_told(report) do
    staff = Accounts.list_administrators!(authorize?: false)

    told =
      Notification
      |> Ash.Query.filter(
        user_id in ^Enum.map(staff, & &1.id) and trigger == "words_held" and
          get_path(payload, ["report_id"]) == ^report.id
      )
      |> Ash.read!(authorize?: false)
      |> MapSet.new(& &1.user_id)

    Enum.reject(staff, &(&1.id in told))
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
