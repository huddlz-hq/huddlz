defmodule Huddlz.Notifications.Senders.RsvpReceived do
  @moduledoc """
  Sender for E1: someone RSVP'd to a huddl the recipient organizes.

  Activity category — preferences and the unsubscribe footer apply.

  Payload keys: `"huddl_id"`, `"huddl_title"`, `"group_name"`,
  `"group_slug"`, `"rsvper_display_name"`.
  """

  @behaviour Huddlz.Notifications.Sender

  import Huddlz.Notifications.Sender

  alias Huddlz.Notifications.Senders.Urls

  @impl true
  def build(user, payload) do
    huddl = text(payload, "huddl_title", "your huddl")
    group = text(payload, "group_name", "your group")
    rsvper = text(payload, "rsvper_display_name", "Someone")

    email(user, :rsvp_received, %{
      subject: "#{rsvper} RSVPd to #{huddl}",
      kicker: "New RSVP · #{group}",
      title: "#{rsvper} is going to #{huddl}",
      paragraphs: [
        [
          "Hi #{user.display_name}, ",
          {:strong, rsvper},
          " just RSVPd to ",
          {:strong, huddl},
          " with ",
          {:strong, group},
          "."
        ]
      ],
      action: {"See who's coming", Urls.huddl_url(payload)}
    })
  end
end
