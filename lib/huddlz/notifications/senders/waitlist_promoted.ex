defmodule Huddlz.Notifications.Senders.WaitlistPromoted do
  @moduledoc """
  Sender for E4: a waitlisted user was promoted to attendee.

  Transactional — the person asked to attend and now can, so no
  preference applies and there is no unsubscribe link. Includes the
  `.ics` calendar attachment.

  Required payload keys:

    * `"huddl_id"` — UUID of the huddl. The sender re-reads the row to
      build the body and attach the live `.ics`.
  """

  @behaviour Huddlz.Notifications.Sender

  import Huddlz.Notifications.Sender

  alias Huddlz.Notifications.Footer

  @impl true
  def build(user, payload) do
    huddl_email(user, :waitlist_promoted, payload, fn huddl, _url ->
      %{
        subject: "You're in: #{huddl.title}",
        kicker: "Off the waitlist",
        paragraphs: [
          [
            "Hi #{user.display_name}, a spot opened up in ",
            {:strong, huddl.title},
            " with ",
            {:strong, huddl.group.name},
            " and you've been promoted from the waitlist. You're now confirmed as an attendee."
          ]
        ],
        aside:
          "The calendar event is attached. Open the huddl page if you need to back out so the spot can go to someone else.",
        footer:
          Footer.account(
            "You're receiving this email because you joined the waitlist for this huddl."
          )
      }
    end)
  end
end
