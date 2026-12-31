defmodule Huddlz.Communities.HuddlMessageReport.Changes.TellStaff do
  @moduledoc """
  Reports the writer's account to huddlz staff, with the words, when the message is a
  threat or a scam, or when an organizer wrote it.
  """
  use Ash.Resource.Change

  alias Huddlz.Accounts
  alias Huddlz.Communities.HuddlMessage

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn _changeset, report ->
      %{message: message} = Ash.load!(report, [message: [:by_organizer]], authorize?: false)

      with {:ok, _told} <- tell(message, report.reason, context.actor), do: {:ok, report}
    end)
  end

  defp tell(%{by_organizer: organizer?} = message, reason, reporter)
       when organizer? or reason in [:threat, :spam] do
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

  defp tell(_message, _reason, _reporter), do: {:ok, :organizers_only}
end
