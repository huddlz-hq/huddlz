defmodule Huddlz.Notifications.Senders.GroupMemberAdded do
  @moduledoc """
  Sender for B2: a user has been added to a (private) group by an
  owner or organizer.

  Sent to the added user. Activity category — preferences and the
  unsubscribe footer apply.

  Required payload keys:

    * `"group_id"` — used for fallback links.
    * `"group_name"` — display name of the group.
    * `"group_slug"` — slug for the group page URL.
  """

  @behaviour Huddlz.Notifications.Sender

  import Huddlz.Notifications.Sender

  alias Huddlz.Notifications.Senders.Urls

  @impl true
  def build(user, payload) do
    group = text(payload, "group_name", "a group")

    email(user, :group_member_added, %{
      subject: "You're now a member of #{group}",
      kicker: "Welcome",
      paragraphs: [
        [
          "Hi #{user.display_name}, you've been added to ",
          {:strong, group},
          " on huddlz. Visit the group page to see upcoming huddlz and say hello."
        ]
      ],
      action: {"Open the group", Urls.group_url(payload)}
    })
  end
end
