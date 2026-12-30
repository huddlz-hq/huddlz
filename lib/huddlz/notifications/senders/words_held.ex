defmodule Huddlz.Notifications.Senders.WordsHeld do
  @moduledoc """
  Sender for G1: the rules check held something a person wrote, because it read as
  a threat or a risk to a child. Sent to every administrator. Transactional.

  Payload keys: `"report_id"` and `"held_as"`, what the words were taken for, if
  the check said. The words are left for the report itself.
  """

  @behaviour Huddlz.Notifications.Sender

  use HuddlzWeb, :verified_routes

  import Huddlz.Notifications.Sender

  alias Huddlz.Notifications.Footer

  @impl true
  def build(user, payload) do
    held_as = text(payload, "held_as", "a threat or a risk to a child")

    email(user, :words_held, %{
      subject: "Held for you to look at: #{held_as}",
      kicker: "Rules check",
      title: "Someone's words were held",
      paragraphs: [
        ["Someone wrote something that reads as ", {:strong, held_as}, "."],
        "It wasn't sent, and nobody else has seen it. Read it and decide whether anything more is needed."
      ],
      action: {"Open the report", url(~p"/admin/reports?#{[review: payload["report_id"]]}")},
      footer: Footer.account("You're receiving this email because you're a huddlz administrator.")
    })
  end
end
