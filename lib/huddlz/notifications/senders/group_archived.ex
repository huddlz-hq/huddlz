defmodule Huddlz.Notifications.Senders.GroupArchived do
  @moduledoc """
  Sender for B6: a group the recipient belongs to was archived, or
  deleted outright. Transactional.

  An archive carries `"archived_at"` and `"group_slug"`; the group's
  history stays reachable. A deletion carries neither.
  """

  @behaviour Huddlz.Notifications.Sender

  use HuddlzWeb, :verified_routes

  import Huddlz.Notifications.Sender

  alias Huddlz.Notifications.Footer
  alias Huddlz.Notifications.Layout

  @impl true
  def build(user, %{"archived_at" => _, "group_slug" => slug} = payload) do
    group = text(payload, "group_name", "a group")

    email(user, :group_archived, %{
      subject: "#{group} has been archived",
      kicker: "Archived",
      title: Layout.sentence_case("#{group} has been archived"),
      paragraphs: [
        [
          "Hi #{user.display_name}, the group ",
          {:strong, group},
          " has been archived on huddlz."
        ],
        "New activity is closed. Your membership and the group's history are preserved, and the owner can restore the group later."
      ],
      action: {"View group history", url(~p"/groups/#{slug}")},
      footer:
        Footer.account("You're receiving this email because you are a member of this group.")
    })
  end

  def build(user, payload) do
    group = text(payload, "group_name", "a group")

    email(user, :group_archived, %{
      subject: "#{group} has been deleted",
      kicker: "Deleted",
      title: Layout.sentence_case("#{group} has been deleted"),
      paragraphs: [
        [
          "Hi #{user.display_name}, the group ",
          {:strong, group},
          " has been deleted on huddlz. You no longer have access to its huddlz or member-only content."
        ]
      ],
      action: {"Browse other groups", url(~p"/discover?#{[scope: "groups"]}")},
      footer:
        Footer.account("You're receiving this email because you were a member of this group.")
    })
  end
end
