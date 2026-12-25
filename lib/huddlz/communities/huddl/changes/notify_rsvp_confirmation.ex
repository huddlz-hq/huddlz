defmodule Huddlz.Communities.Huddl.Changes.NotifyRsvpConfirmation do
  @moduledoc """
  Enqueues E3 (rsvp_confirmation) email when a user RSVPs to a huddl.
  Sent to the actor (the rsvper) themselves, not to organizers — that's
  E1's job.

  No-ops on duplicate RSVPs: `Huddl.Changes.Rsvp` only sets
  `cs.context[:rsvp_created]` on the create path. If the attendee row
  already existed, the action still succeeds but no email fires.
  """

  use Ash.Resource.Change

  alias Huddlz.Communities.Huddl.Changes.RecipientHelpers
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Payload

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn cs, huddl ->
      with true <- cs.context[:rsvp_created] == true,
           %{id: _} = actor <- RecipientHelpers.actor(cs) do
        huddl = Ash.load!(huddl, [:group], authorize?: false)
        payload = Payload.huddl(huddl, [:starts_at, :time_zone])
        Notifications.deliver(actor, :rsvp_confirmation, payload)
        {:ok, huddl}
      else
        _ -> {:ok, huddl}
      end
    end)
  end
end
