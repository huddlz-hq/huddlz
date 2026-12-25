defmodule Huddlz.Notifications.Senders.GroupRoleChanged do
  @moduledoc """
  Sender for B5: the recipient's role in a group changed.

  Activity category — preferences and the unsubscribe footer apply.

  Payload keys: `"group_name"`, `"group_slug"`, `"previous_role"`, `"new_role"`.
  """

  @behaviour Huddlz.Notifications.Sender

  import Huddlz.Notifications.Sender

  alias Huddlz.Notifications.Senders.Urls

  @impl true
  def build(user, payload) do
    group = text(payload, "group_name", "the group")
    previous = to_string(payload["previous_role"] || "member")
    new_role = to_string(payload["new_role"] || "member")

    email(user, :group_role_changed, %{
      subject: "Your role in #{group} changed",
      kicker: "Your role",
      title: "You're now #{article(new_role)} #{new_role} of #{group}",
      paragraphs: [
        [
          "Hi #{user.display_name}, your role in ",
          {:strong, group},
          " changed from ",
          {:strong, previous},
          " to ",
          {:strong, new_role},
          "."
        ]
      ],
      action: {"Open the group", Urls.group_url(payload)}
    })
  end
end
