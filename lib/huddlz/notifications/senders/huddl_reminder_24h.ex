defmodule Huddlz.Notifications.Senders.HuddlReminder24h do
  @moduledoc """
  Sender for D1: 24-hour reminder for an upcoming huddl.

  Sent to every user who has RSVP'd at fire time (resolved by the
  scheduler, not at huddl creation time). Activity category —
  preferences and the unsubscribe footer apply.

  Required payload keys:

    * `"huddl_id"` — UUID of the huddl. The sender re-reads the row
      to construct the email body and attach the live `.ics`. This
      is the documented exception to the "stateless sender" rule;
      the alternative (embedding the binary `.ics` in the JSONB
      payload) is awkward and the row read is cheap relative to
      `Mailer.deliver`.
  """

  @behaviour Huddlz.Notifications.Sender

  import Huddlz.Notifications.Sender

  @impl true
  def build(user, payload) do
    huddl_email(user, :huddl_reminder_24h, payload, fn huddl, _url ->
      %{
        subject: "Tomorrow: #{huddl.title}",
        kicker: "Reminder · tomorrow",
        title: "#{huddl.title} starts tomorrow",
        paragraphs: [
          [
            "Hi #{user.display_name}, you're going to ",
            {:strong, huddl.title},
            " with ",
            {:strong, huddl.group.name},
            " in about 24 hours. Here is what you need."
          ]
        ],
        aside: "The calendar event is attached, in case it is not on your calendar yet."
      }
    end)
  end
end
