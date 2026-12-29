defmodule Huddlz.Notifications.Senders.HuddlReminder24h do
  @moduledoc """
  Sender for D1: 24-hour reminder for an upcoming huddl.

  Sent to everyone going at fire time (resolved by the scheduler, not at
  huddl creation time). Activity category — preferences and the unsubscribe
  footer apply.

  A huddl published less than a day ahead gets this reminder straight away,
  so it can be about today.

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

  alias Huddlz.Notifications.DateTimeFormatter

  @impl true
  def build(user, payload) do
    huddl_email(user, :huddl_reminder_24h, payload, fn huddl, _url ->
      day =
        if DateTimeFormatter.today?(huddl.starts_at, huddl.time_zone),
          do: "today",
          else: "tomorrow"

      %{
        subject: "#{String.capitalize(day)}: #{huddl.title}",
        kicker: "Reminder · #{day}",
        title: "#{huddl.title} starts #{day}",
        paragraphs: [
          [
            "Hi #{user.display_name}, you're going to ",
            {:strong, huddl.title},
            " with ",
            {:strong, huddl.group.name},
            " #{day}. Here is what you need."
          ]
        ],
        aside: "A calendar file is attached, in case the huddl is not on your calendar yet."
      }
    end)
  end
end
