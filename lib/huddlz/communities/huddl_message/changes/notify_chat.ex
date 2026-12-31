defmodule Huddlz.Communities.HuddlMessage.Changes.NotifyChat do
  @moduledoc """
  Tells the group's organizers, and everyone who has written in the chat, that there
  is something new in it. They hear once, in their inbox, and nothing more until
  they've looked.
  """
  use Ash.Resource.Change

  alias Huddlz.Communities.Huddl.Changes.RecipientHelpers
  alias Huddlz.Communities.HuddlMessage
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Payload

  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, message ->
      huddl = RecipientHelpers.huddl!(message.huddl_id)
      people = RecipientHelpers.group_organizer_user_ids(huddl.group_id) ++ writers(huddl.id)

      people
      |> Enum.uniq()
      |> List.delete(message.author_id)
      |> Notifications.deliver_to_inbox(:chat_messages, Payload.huddl(huddl))

      {:ok, message}
    end)
  end

  defp writers(huddl_id) do
    HuddlMessage
    |> Ash.Query.filter(huddl_id == ^huddl_id)
    |> Ash.Query.distinct(:author_id)
    |> Ash.Query.select([:author_id])
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.author_id)
  end
end
