defmodule Huddlz.Communities.HuddlMessageReport.Changes.TellOrganizers do
  @moduledoc """
  Tells the group's organizers the first time a message is reported. The notice
  leaves out the words and who wrote or reported them; the message is marked on the
  huddl's page.
  """
  use Ash.Resource.Change

  alias Huddlz.Communities.Huddl.Changes.RecipientHelpers
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Payload

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, report ->
      %{message: message} = Ash.load!(report, [message: [:reports]], authorize?: false)
      with :ok <- tell(message), do: {:ok, report}
    end)
  end

  defp tell(%{reports: [_first]} = message) do
    huddl = RecipientHelpers.huddl!(message.huddl_id)

    huddl.group_id
    |> RecipientHelpers.group_organizer_user_ids()
    |> Notifications.deliver_many(
      :message_reported,
      huddl |> Payload.huddl() |> Map.put("message_id", message.id)
    )
  end

  defp tell(_message), do: :ok
end
