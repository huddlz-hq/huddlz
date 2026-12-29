defmodule Huddlz.Notifications.Senders.RsvpCancelled do
  @moduledoc """
  Sender for E2: someone cancelled their RSVP to a huddl the recipient
  organizes.

  Activity category — preferences and the unsubscribe footer apply.

  Payload keys: `"huddl_id"`, `"huddl_title"`, `"group_name"`, `"group_slug"`,
  and `"rsvper_display_name"` for an organizer who is going or `"going_count"`
  for one who is not.
  """

  @behaviour Huddlz.Notifications.Sender

  import Huddlz.Notifications.Sender

  alias Huddlz.Notifications.Senders.RsvpNames

  @impl true
  def build(user, payload) do
    huddl = text(payload, "huddl_title", "your huddl")
    group = text(payload, "group_name", "your group")
    rsvper = text(payload, "rsvper_display_name", "Someone")

    spec = %{
      subject: "#{rsvper} cancelled their RSVP to #{huddl}",
      kicker: "RSVP cancelled · #{group}",
      title: "#{rsvper} can't make #{huddl}",
      paragraphs: [
        [
          "Hi #{user.display_name}, ",
          {:strong, text(payload, "rsvper_display_name", "someone")},
          " cancelled their RSVP to ",
          {:strong, huddl},
          " with ",
          {:strong, group},
          "."
        ]
      ]
    }

    email(user, :rsvp_cancelled, Map.merge(spec, RsvpNames.closing(payload)))
  end
end
