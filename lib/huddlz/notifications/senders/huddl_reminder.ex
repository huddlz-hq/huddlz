defmodule Huddlz.Notifications.Senders.HuddlReminder do
  @moduledoc """
  Sender for D1: a reminder of a huddl the recipient is going to, at a time
  they chose. Activity category — preferences and the unsubscribe footer apply.

  It can be retried later than that time, so the words go by how far off the
  huddl is when it is sent. In its last two hours it is "starting soon", and
  the button is the call itself when the recipient may see the virtual link.

  Required payload keys:

    * `"huddl_id"` — UUID of the huddl. The sender re-reads the row
      to construct the email body and attach the live `.ics`. This
      is the documented exception to the "stateless sender" rule;
      the alternative (embedding the binary `.ics` in the JSONB
      payload) is awkward and the row read is cheap relative to
      `Mailer.deliver`.
    * `"minutes_before"` — the time chosen, which the unsubscribe link turns off.
  """

  @behaviour Huddlz.Notifications.Sender

  import Huddlz.Notifications.Sender

  alias Huddlz.Communities.Huddl
  alias Huddlz.Notifications.DateTimeFormatter

  @impl true
  def build(user, payload) do
    huddl_email(user, {:huddl_reminder, payload["minutes_before"]}, payload, fn huddl, url ->
      {lead, starts} = DateTimeFormatter.countdown(huddl.starts_at, huddl.time_zone)
      {action, aside} = call_to_action(lead, huddl, url)

      %{
        subject: "#{lead}: #{huddl.title}",
        kicker: "Reminder · #{lead}",
        title: "#{huddl.title} #{starts}",
        paragraphs: [
          [
            "Hi #{user.display_name}, ",
            {:strong, huddl.title},
            " with ",
            {:strong, huddl.group.name},
            " #{starts}. Here is what you need."
          ]
        ],
        action: action,
        aside: aside
      }
    end)
  end

  defp call_to_action("Starting soon", %Huddl{virtual_link: link}, huddl_url)
       when is_binary(link) and link != "" do
    {{"Join the call", link}, ["Or open the huddl page: ", {:link, huddl_url, huddl_url}]}
  end

  defp call_to_action(_lead, _huddl, huddl_url) do
    {{"Open the huddl", huddl_url},
     "A calendar file is attached, in case the huddl is not on your calendar yet."}
  end
end
