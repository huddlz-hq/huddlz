defmodule Huddlz.Communities.Huddl.Changes.NotifyOrganizers do
  @moduledoc """
  Tells the group's owner and organizers, deduplicated and without the actor,
  that the actor RSVPed (E1, `rsvp_received`) or cancelled an RSVP (E2,
  `rsvp_cancelled`). Organizers who are going, or on the waitlist, are told who
  it was; the rest are told how many are going (ADR-0008).

    * `:trigger` — the notification to deliver.
    * `:when` — the context flag set by the change that wrote or removed the
      row. A repeated RSVP, or cancelling with no RSVP, leaves it unset, so
      the action still succeeds but no email fires.
  """
  use Ash.Resource.Change

  alias Huddlz.Communities.Huddl.Changes.RecipientHelpers
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Payload

  @impl true
  def change(changeset, opts, _context) do
    Ash.Changeset.after_action(changeset, fn cs, huddl ->
      with true <- cs.context[opts[:when]] == true,
           %{id: _} = actor <- RecipientHelpers.actor(cs) do
        # Loaded for the notification only: the action returns the record as it was.
        huddl
        |> Ash.load!([:group, :rsvp_count], authorize?: false)
        |> deliver(actor, opts[:trigger])
      end

      {:ok, huddl}
    end)
  end

  defp deliver(huddl, actor, trigger) do
    organizers = RecipientHelpers.group_organizer_user_ids(huddl.group_id, exclude: actor.id)
    spots = RecipientHelpers.rsvp_user_ids(huddl.id)
    {with_spot, without_spot} = Enum.split_with(organizers, &(&1 in spots))

    named = %{"rsvper_id" => actor.id, "rsvper_display_name" => to_string(actor.display_name)}
    counted = %{"going_count" => huddl.rsvp_count}

    for {user_ids, details} <- [{with_spot, named}, {without_spot, counted}],
        do:
          Notifications.deliver_many(user_ids, trigger, Map.merge(Payload.huddl(huddl), details))
  end
end
