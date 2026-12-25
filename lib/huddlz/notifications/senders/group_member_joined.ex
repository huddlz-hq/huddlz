defmodule Huddlz.Notifications.Senders.GroupMemberJoined do
  @moduledoc """
  Sender for B1: someone joined a group the recipient organizes.

  Activity category — preferences and the unsubscribe footer apply.

  Payload keys: `"group_name"`, `"group_slug"`, `"joiner_display_name"`.
  """

  @behaviour Huddlz.Notifications.Sender

  import Huddlz.Notifications.Sender

  alias Huddlz.Notifications.Senders.Urls

  @impl true
  def build(user, payload) do
    group = text(payload, "group_name", "your group")
    joiner = text(payload, "joiner_display_name", "Someone")

    email(user, :group_member_joined, %{
      subject: "#{joiner} joined #{group}",
      kicker: "New member",
      paragraphs: [
        [
          "Hi #{user.display_name}, ",
          {:strong, joiner},
          " just joined your group ",
          {:strong, group},
          ". Say hi or check out the group page."
        ]
      ],
      action: {"Open the group", Urls.group_url(payload)}
    })
  end
end
