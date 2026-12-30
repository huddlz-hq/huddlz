defmodule Huddlz.Communities.HuddlUpdate.Changes.NotifyPeopleGoing do
  @moduledoc """
  Tells everyone an update is for that it's there; see
  `Huddlz.Communities.HuddlUpdate.recipients/2`. The update's `:sent_to` metadata says
  how many they were.
  """
  use Ash.Resource.Change

  alias Huddlz.Communities.HuddlUpdate
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Payload

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, update ->
      recipients = HuddlUpdate.recipients(update.huddl_id, update.author_id)

      with :ok <- Notifications.deliver_many(recipients, :organizer_update, payload(update)),
           do: {:ok, Ash.Resource.put_metadata(update, :sent_to, length(recipients))}
    end)
  end

  # Carries the update's id and not its words, so a removed update is gone from
  # every inbox and from the emails still waiting to go out.
  defp payload(update) do
    %{huddl: huddl, author: author} =
      Ash.load!(update, [:author, huddl: [:group]], authorize?: false)

    huddl
    |> Payload.huddl()
    |> Map.merge(%{"update_id" => update.id, "author_name" => author.display_name})
  end
end
