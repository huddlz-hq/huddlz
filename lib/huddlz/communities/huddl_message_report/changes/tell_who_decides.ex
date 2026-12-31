defmodule Huddlz.Communities.HuddlMessageReport.Changes.TellWhoDecides do
  @moduledoc """
  Tells whoever decides about a reported message.

  The group's organizers hear about a message once, unless one of them had written it.
  Their notice says what's wrong, and leaves out the words and who wrote or reported
  them; the message is marked on the huddl's page.

  Staff get a report of the writer's account, with the words, when the message is a
  threat or a scam, or when an organizer wrote it.
  """
  use Ash.Resource.Change

  alias Huddlz.{Accounts, Communities, Notifications}
  alias Huddlz.Accounts.AccountReport.Reason
  alias Huddlz.Communities.Huddl.Changes.RecipientHelpers
  alias Huddlz.Communities.HuddlMessage
  alias Huddlz.Notifications.Payload

  @impl true
  def change(changeset, _opts, %{actor: reporter}),
    do: Ash.Changeset.before_action(changeset, &tell_after(&1, reporter))

  defp tell_after(changeset, reporter) do
    # Without the reporter, whatever is in a private huddl counts as not there.
    message =
      changeset
      |> Ash.Changeset.get_attribute(:message_id)
      |> Communities.get_huddl_message!(
        load: [:by_organizer, :report_reasons],
        actor: reporter,
        authorize?: false
      )

    changeset
    |> Ash.Changeset.force_change_attribute(:staff_only, message.by_organizer)
    |> Ash.Changeset.after_action(fn _changeset, report ->
      with :ok <- tell_organizers(message, report),
           :ok <- tell_staff(message, report, reporter),
           do: {:ok, report}
    end)
  end

  defp tell_organizers(%{report_reasons: []} = message, %{staff_only: false} = report) do
    huddl = RecipientHelpers.huddl!(message.huddl_id)

    huddl.group_id
    |> RecipientHelpers.group_organizer_user_ids()
    |> Notifications.deliver_many(
      :message_reported,
      huddl
      |> Payload.huddl()
      |> Map.merge(%{"message_id" => message.id, "reason" => Reason.label(report.reason)})
    )
  end

  defp tell_organizers(_message, _report), do: :ok

  defp tell_staff(message, report, reporter) do
    if report.staff_only or Reason.for_staff?(report.reason) do
      account_report = %{
        reported_user_id: message.author_id,
        reason: report.reason,
        details: HuddlMessage.quote_for_staff(message),
        source_type: :huddl,
        source_id: message.huddl_id
      }

      with {:ok, _report} <- Accounts.report_account(account_report, actor: reporter), do: :ok
    else
      :ok
    end
  end
end
