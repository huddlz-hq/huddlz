defmodule Huddlz.Accounts.AccountReport.Changes.TellOfReport do
  @moduledoc """
  Tells every administrator that an account was reported: once until its reports
  are handled, once more when someone reports it as a threat, and once more when a
  report pauses its chat. The notice says only what's wrong, and leads to the report.
  """
  use Ash.Resource.Change

  alias Huddlz.Accounts
  alias Huddlz.Accounts.AccountReport.Reason
  alias Huddlz.Accounts.User
  alias Huddlz.Notifications

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, report ->
      with :ok <- tell(report), do: {:ok, report}
    end)
  end

  defp tell(%{__metadata__: %{upsert_skipped: true}}), do: :ok

  defp tell(%{reason: reason} = report) do
    alike = if reason == :threat, do: [reason: :threat], else: []

    cond do
      pauses_chat?(report) -> tell(report, %{"paused_by" => User.reporters_to_pause()})
      only_one?(report, alike) -> tell(report, %{})
      true -> :ok
    end
  end

  defp tell(report, more) do
    [authorize?: false]
    |> Accounts.list_administrators!()
    |> Enum.map(& &1.id)
    |> Notifications.deliver_many(
      :account_reported,
      Map.merge(more, %{"report_id" => report.id, "reason" => Reason.label(report.reason)})
    )
  end

  # The last person it takes, with the first report they have open.
  defp pauses_chat?(report) do
    user =
      Accounts.get_user!(report.reported_user_id, load: [:open_reporter_count], authorize?: false)

    user.open_reporter_count == User.reporters_to_pause() and
      only_one?(report, reporter_id: report.reporter_id)
  end

  defp only_one?(report, alike) do
    match?(
      [_only],
      Accounts.list_account_reports!(false, %{reported_user_id: report.reported_user_id},
        query: [filter: alike, limit: 2],
        authorize?: false
      )
    )
  end
end
