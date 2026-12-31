defmodule Huddlz.Accounts.AccountReport.Changes.TellOfReport do
  @moduledoc """
  Tells every administrator that an account was reported: once until its reports
  are handled, and always about a threat. The notice says only what's wrong, and
  leads to the report.
  """
  use Ash.Resource.Change

  alias Huddlz.Accounts
  alias Huddlz.Accounts.AccountReport.Reason
  alias Huddlz.Notifications

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, report ->
      with :ok <- tell(report, news?(report)), do: {:ok, report}
    end)
  end

  defp news?(%{__metadata__: %{upsert_skipped: true}}), do: false
  defp news?(%{reason: :threat}), do: true

  defp news?(%{reported_user_id: id}) do
    open = Accounts.list_account_reports!(false, %{reported_user_id: id}, authorize?: false)
    match?([_only], open)
  end

  defp tell(_report, false), do: :ok

  defp tell(report, true) do
    [authorize?: false]
    |> Accounts.list_administrators!()
    |> Enum.map(& &1.id)
    |> Notifications.deliver_many(:account_reported, %{
      "report_id" => report.id,
      "reason" => Reason.label(report.reason)
    })
  end
end
