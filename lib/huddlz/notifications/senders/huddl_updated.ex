defmodule Huddlz.Notifications.Senders.HuddlUpdated do
  @moduledoc """
  Sender for C2: a huddl the recipient RSVP'd to was meaningfully
  updated.

  Sent to everyone with an RSVP or waitlist spot except the actor. Activity
  category — preferences and the unsubscribe footer apply. When the payload
  carries the full schedule an updated `.ics` is attached for the people who
  are going; the waitlist has nothing to put on a calendar yet.

  Required payload keys:

    * `"huddl_id"`, `"huddl_title"`, `"starts_at_iso"`, `"group_name"`,
      `"group_slug"`, `"changed_fields"`.
  """

  @behaviour Huddlz.Notifications.Sender

  import Huddlz.Notifications.Sender

  alias Huddlz.Notifications.HuddlAccess
  alias Huddlz.Notifications.ICS
  alias Huddlz.Notifications.Layout
  alias Huddlz.Notifications.Senders.ChangedFields
  alias Huddlz.Notifications.Senders.Urls

  @impl true
  def build(user, payload) do
    huddl = text(payload, "huddl_title", "a huddl")
    group = text(payload, "group_name", "a group")

    payload =
      Map.put(payload, "virtual_link", HuddlAccess.virtual_link(payload["huddl_id"], user))

    calendar? =
      payload["attach_calendar"] != false and
        Enum.all?(~w(huddl_id huddl_title starts_at_iso ends_at_iso), &is_binary(payload[&1])) and
        HuddlAccess.going?(payload["huddl_id"], user)

    message =
      email(user, :huddl_updated, %{
        subject: "Updated: #{huddl}",
        kicker: "Updated · #{group}",
        title: Layout.sentence_case(huddl),
        paragraphs: [
          [
            "Hi #{user.display_name}, ",
            {:strong, huddl},
            " with ",
            {:strong, group},
            " has been updated."
          ],
          ["What changed: ", {:strong, ChangedFields.summary(payload)}, "."]
        ],
        facts: Layout.huddl_facts(payload),
        action: {"See the latest details", Urls.huddl_url(payload)},
        aside: if(calendar?, do: "An updated calendar event is attached.")
      })

    if calendar?, do: attach_calendar(message, ICS.updated_huddl(payload)), else: message
  end
end
