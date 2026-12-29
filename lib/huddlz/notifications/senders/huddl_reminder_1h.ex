defmodule Huddlz.Notifications.Senders.HuddlReminder1h do
  @moduledoc """
  Sender for D2: 1-hour reminder for an upcoming huddl.

  Sent to everyone going at fire time. Activity category — preferences and
  the unsubscribe footer apply. When the recipient may see the virtual link,
  the button is the call itself.

  A huddl scheduled at the last minute gets this straight away, so it can be
  minutes off: the words are "starts soon", and the facts give the time.

  Required payload keys:

    * `"huddl_id"` — UUID of the huddl. The sender re-reads the row to
      build the body and attach the live `.ics`.
  """

  @behaviour Huddlz.Notifications.Sender

  import Huddlz.Notifications.Sender

  alias Huddlz.Communities.Huddl

  @impl true
  def build(user, payload) do
    huddl_email(user, :huddl_reminder_1h, payload, fn huddl, huddl_url ->
      {action, aside} = call_to_action(huddl, huddl_url)

      %{
        subject: "Starting soon: #{huddl.title}",
        kicker: "Reminder · starting soon",
        title: "#{huddl.title} starts soon",
        paragraphs: [
          [
            "Hi #{user.display_name}, ",
            {:strong, huddl.title},
            " with ",
            {:strong, huddl.group.name},
            " starts soon."
          ]
        ],
        action: action,
        aside: aside
      }
    end)
  end

  defp call_to_action(%Huddl{virtual_link: link}, huddl_url)
       when is_binary(link) and link != "" do
    {{"Join the call", link}, ["Or open the huddl page: ", {:link, huddl_url, huddl_url}]}
  end

  defp call_to_action(_huddl, huddl_url) do
    {{"Open the huddl", huddl_url}, "A calendar file is attached."}
  end
end
