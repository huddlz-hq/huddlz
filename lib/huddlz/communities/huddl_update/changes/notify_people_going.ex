defmodule Huddlz.Communities.HuddlUpdate.Changes.NotifyPeopleGoing do
  @moduledoc """
  Tells everyone with an RSVP that there's an update, except its writer. The waitlist
  isn't told, since an update is for the people who will be there.
  """
  use Ash.Resource.Change

  alias Huddlz.Communities.Huddl.Changes.RecipientHelpers
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Payload

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, update ->
      going = RecipientHelpers.going_user_ids(update.huddl_id) -- [update.author_id]

      with :ok <- Notifications.deliver_many(going, :organizer_update, payload(update)),
           do: {:ok, update}
    end)
  end

  # Carries the update's id and not its words, so a removed update is gone from
  # every inbox and from the emails still waiting to go out.
  defp payload(update) do
    %{author: author} = Ash.load!(update, :author, authorize?: false)

    update.huddl_id
    |> RecipientHelpers.huddl!()
    |> Payload.huddl()
    |> Map.merge(%{"update_id" => update.id, "author_name" => author.display_name})
  end
end
