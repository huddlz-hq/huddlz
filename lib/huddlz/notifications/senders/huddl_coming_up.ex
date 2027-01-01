defmodule Huddlz.Notifications.Senders.HuddlComingUp do
  @moduledoc """
  Sender for D2: a huddl in one of the recipient's groups is coming up, and they
  have neither RSVPd nor joined its waitlist. Sent at the times they chose.
  Activity category — preferences and the unsubscribe footer apply.

  Takes the payload of `Huddlz.Notifications.Senders.HuddlNew`, and
  `"minutes_before"`: the time chosen, which the unsubscribe link turns off.
  """

  @behaviour Huddlz.Notifications.Sender

  import Huddlz.Notifications.Sender

  alias Huddlz.Notifications.Layout
  alias Huddlz.Notifications.Senders.Urls

  @impl true
  def build(user, payload) do
    huddl = text(payload, "huddl_title", "a huddl")
    group = text(payload, "group_name", "a group")

    email(user, {:huddl_coming_up, payload["minutes_before"]}, %{
      subject: "Coming up in #{group}: #{huddl}",
      kicker: "Coming up · #{group}",
      title: Layout.sentence_case(huddl),
      paragraphs: [
        [
          "Hi #{user.display_name}, this huddl with ",
          {:strong, group},
          " is coming up and you haven't RSVPd. RSVP if you can make it."
        ]
      ],
      facts: Layout.huddl_facts(payload),
      action: {"See the huddl and RSVP", Urls.huddl_url(payload)}
    })
  end
end
