defmodule Huddlz.Communities.Huddl.Changes.NotifyCancelled do
  @moduledoc """
  Enqueues C3 (huddl_cancelled) notifications when a published huddl is
  cancelled.

  Captures attendee user_ids and the huddl's display fields in
  `before_action`. The actor cancelling the huddl is excluded from the
  recipients, and so is anyone holding a spot who can no longer open the
  huddl: once cancelled it is readable by everyone with RSVP history, so
  that has to be decided first. Fans out emails in `after_action` once the
  cancellation commits.
  """

  use Ash.Resource.Change

  alias Huddlz.Communities.Huddl.Changes.RecipientHelpers
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Payload

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.before_action(&capture_recipients_and_payload/1)
    |> Ash.Changeset.after_action(&notify/2)
  end

  defp capture_recipients_and_payload(cs) do
    if notification_due?(cs) do
      capture_notification(cs)
    else
      cs
    end
  end

  defp capture_notification(cs) do
    huddl = Ash.load!(cs.data, [:group], authorize?: false)

    recipients =
      huddl.id
      |> RecipientHelpers.rsvp_user_ids(exclude: RecipientHelpers.actor_id(cs))
      |> RecipientHelpers.readers(huddl.id)

    reason = Ash.Changeset.get_argument(cs, :cancellation_reason) || huddl.cancellation_reason

    payload =
      huddl
      |> Payload.huddl([:starts_at, :ends_at, :time_zone, :event_type, :physical_location])
      |> Map.put("cancellation_reason", reason)

    cs
    |> Ash.Changeset.put_context(:huddl_cancelled_recipients, recipients)
    |> Ash.Changeset.put_context(:huddl_cancelled_payload, payload)
  end

  defp notify(cs, huddl) do
    if notification_due?(cs) do
      recipients = cs.context[:huddl_cancelled_recipients] || []
      payload = cs.context[:huddl_cancelled_payload] || %{}

      with :ok <- Notifications.deliver_many(recipients, :huddl_cancelled, payload),
           do: {:ok, huddl}
    else
      {:ok, huddl}
    end
  end

  defp notification_due?(cs), do: cs.context[:lifecycle_transition] == :cancelled
end
