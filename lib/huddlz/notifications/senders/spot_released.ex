defmodule Huddlz.Notifications.Senders.SpotReleased do
  @moduledoc """
  Sender for E5: a huddl became members only, itself or with its group, and
  the recipient, who isn't a member, lost their RSVP or waitlist spot.
  Transactional: they may have been planning to turn up.

  The payload is `Huddlz.Notifications.Payload.closed_huddl/2`.
  """

  @behaviour Huddlz.Notifications.Sender

  use HuddlzWeb, :verified_routes

  import Huddlz.Notifications.Sender

  alias Huddlz.Notifications.Footer
  alias Huddlz.Notifications.Layout
  alias Huddlz.Notifications.Senders.Urls

  @impl true
  def build(user, payload) do
    huddl = text(payload, "closed_huddl", "a huddl")
    group = text(payload, "group_name", "a group")

    email(user, :spot_released, %{
      subject: "Your spot was released: #{huddl}",
      kicker: "Spot released",
      title: "Your spot at #{huddl} was released",
      paragraphs:
        [
          [
            "Hi #{user.display_name}, only members of ",
            {:strong, group},
            " can go to ",
            {:strong, huddl},
            " now, so you're no longer signed up."
          ]
        ] ++ join_paragraphs(payload, group),
      facts: Layout.huddl_facts(payload),
      action: {"See what you're going to", url(~p"/agenda")},
      footer: Footer.account("You're receiving this email because you had a spot at this huddl.")
    })
  end

  defp join_paragraphs(%{"group_slug" => _} = payload, group) do
    [
      [
        "Still want to go? ",
        {:link, "Join #{group}", Urls.group_url(payload)},
        " and RSVP again."
      ]
    ]
  end

  defp join_paragraphs(_payload, _group), do: []
end
