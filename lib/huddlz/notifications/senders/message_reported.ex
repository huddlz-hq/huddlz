defmodule Huddlz.Notifications.Senders.MessageReported do
  @moduledoc """
  Sender for C7: someone reported a message in the chat of a huddl the recipient
  organizes. Activity category.

  Payload keys: `"huddl_id"`, `"huddl_title"`, `"group_name"`, `"group_slug"`,
  `"message_id"` and `"reason"`, what the reporter said is wrong. The words, and who
  wrote or reported them, are left out.
  """

  @behaviour Huddlz.Notifications.Sender

  import Huddlz.Notifications.Sender

  alias Huddlz.Notifications.Senders.Urls

  @impl true
  def build(user, payload) do
    huddl = text(payload, "huddl_title", "your huddl")

    email(user, :message_reported, %{
      subject: "A message was reported: #{huddl}",
      kicker: "Chat · #{text(payload, "group_name", "your group")}",
      title: "Someone reported a message",
      paragraphs: [
        [
          "Someone asked you to look at a message in the chat of ",
          {:strong, huddl},
          ". It's marked as reported on the huddl's page."
        ],
        ["What's wrong: ", {:strong, text(payload, "reason", "Something else")}, "."],
        "Remove it if it doesn't belong there. If it's fine, leave it."
      ],
      action: {"See the message", Urls.huddl_url(payload) <> "#message-#{payload["message_id"]}"}
    })
  end
end
