defmodule Huddlz.Notifications.Senders.GroupMemberRemoved do
  @moduledoc """
  Sender for B3: the recipient was removed from a group. Transactional.

  Payload keys: `"group_name"`.
  """

  @behaviour Huddlz.Notifications.Sender

  use HuddlzWeb, :verified_routes

  import Huddlz.Notifications.Sender

  alias Huddlz.Notifications.Footer

  @impl true
  def build(user, payload) do
    group = text(payload, "group_name", "a group")

    email(user, :group_member_removed, %{
      subject: "You were removed from #{group}",
      kicker: "Membership",
      paragraphs: [
        [
          "Hi #{user.display_name}, you have been removed from ",
          {:strong, group},
          " on huddlz. You've lost access to its members-only huddlz, and any RSVPs you had to upcoming ones."
        ],
        "If you think this was a mistake, reach out to the group's owner directly."
      ],
      action: {"Browse other groups", url(~p"/discover?#{[scope: "groups"]}")},
      footer:
        Footer.account("You're receiving this email because you were a member of this group.")
    })
  end
end
