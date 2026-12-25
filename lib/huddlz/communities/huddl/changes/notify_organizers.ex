defmodule Huddlz.Communities.Huddl.Changes.NotifyOrganizers do
  @moduledoc """
  Tells the group's owner and organizers, deduplicated and without the actor,
  that the actor RSVPed (E1, `rsvp_received`) or cancelled an RSVP (E2,
  `rsvp_cancelled`).

    * `:trigger` — the notification to deliver.
    * `:when` — the context flag set by the change that wrote or removed the
      row. A repeated RSVP, or cancelling with no RSVP, leaves it unset, so
      the action still succeeds but no email fires.
  """
  use Ash.Resource.Change

  alias Huddlz.Communities.Huddl.Changes.RecipientHelpers

  @impl true
  def change(changeset, opts, _context) do
    Ash.Changeset.after_action(changeset, fn cs, huddl ->
      with true <- cs.context[opts[:when]] == true,
           %{id: _} = actor <- RecipientHelpers.actor(cs) do
        # Loaded for the notification only: the action returns the record as it was.
        huddl |> Ash.load!([:group], authorize?: false) |> deliver(actor, opts[:trigger])
      end

      {:ok, huddl}
    end)
  end

  defp deliver(huddl, actor, trigger) do
    payload = %{
      "huddl_id" => huddl.id,
      "huddl_title" => to_string(huddl.title),
      "group_name" => to_string(huddl.group.name),
      "group_slug" => to_string(huddl.group.slug),
      "rsvper_id" => actor.id,
      "rsvper_display_name" => to_string(actor.display_name)
    }

    huddl.group_id
    |> RecipientHelpers.group_organizer_user_ids(exclude: actor.id)
    |> RecipientHelpers.deliver_each(trigger, payload)
  end
end
