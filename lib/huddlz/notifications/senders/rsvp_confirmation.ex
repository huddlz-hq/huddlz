defmodule Huddlz.Notifications.Senders.RsvpConfirmation do
  @moduledoc """
  Sender for E3: confirmation to a user that their RSVP was recorded.

  Sent to the user themselves at RSVP time. Activity category —
  preferences and the unsubscribe footer apply. Includes an `.ics`
  calendar attachment so the recipient can save the huddl to their
  calendar.

  A drop-in (someone who has not joined the group, see ADR-0011) gets one
  more paragraph after the facts saying who hosts the huddl and that joining
  is how they hear about the next one. Members see nothing extra.

  Required payload keys:

    * `"huddl_id"` — UUID of the huddl. The sender re-reads the row
      to construct the email body and attach the live `.ics`. Same
      pattern as the D1/D2 reminder senders.
  """

  @behaviour Huddlz.Notifications.Sender

  use HuddlzWeb, :verified_routes

  import Huddlz.Notifications.Sender

  alias Huddlz.Communities

  @impl true
  def build(user, payload) do
    huddl_email(user, :rsvp_confirmation, payload, fn huddl, _url ->
      %{
        subject: "You're going to #{huddl.title}",
        kicker: "You're going",
        title: huddl.title,
        paragraphs: [
          [
            "Hi #{user.display_name}, you're confirmed for ",
            {:strong, huddl.title},
            " with ",
            {:strong, huddl.group.name},
            "."
          ]
        ],
        closing: join_suggestion(user, huddl.group),
        aside: "A calendar file is attached so you can save the huddl to your calendar."
      }
    end)
  end

  defp join_suggestion(user, group) do
    if Communities.drop_in?(group.id, actor: user) do
      [
        [
          "Hosted by ",
          {:strong, group.name},
          ". You're not a member yet; joining is how you hear about their next huddlz. ",
          {:link, "See the group",
           url(~p"/groups/#{group.slug}?#{[from: :rsvp_confirmation_email]}")},
          "."
        ]
      ]
    else
      []
    end
  end
end
