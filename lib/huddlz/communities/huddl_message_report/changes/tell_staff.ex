defmodule Huddlz.Communities.HuddlMessageReport.Changes.TellStaff do
  @moduledoc """
  Reports the writer's account to huddlz staff, with the words, when the message is a
  threat or a scam, or when an organizer wrote it.
  """
  use Ash.Resource.Change

  alias Huddlz.Accounts
  alias Huddlz.Accounts.AccountReport.Reason
  alias Huddlz.Communities.HuddlMessage

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn _changeset, report ->
      %{message: message} = Ash.load!(report, [message: [:by_organizer]], authorize?: false)

      if message.by_organizer or Reason.for_staff?(report.reason),
        do: tell(report, message, context.actor),
        else: {:ok, report}
    end)
  end

  defp tell(report, message, reporter) do
    with {:ok, _told} <- report_writer(message, report.reason, reporter), do: {:ok, report}
  end

  defp report_writer(message, reason, reporter) do
    Accounts.report_account(
      %{
        reported_user_id: message.author_id,
        reason: reason,
        details: HuddlMessage.quote_for_staff(message),
        source_type: :huddl,
        source_id: message.huddl_id
      },
      actor: reporter
    )
  end
end
