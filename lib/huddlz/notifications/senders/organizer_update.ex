defmodule Huddlz.Notifications.Senders.OrganizerUpdate do
  @moduledoc """
  Sender for C5: an organizer wrote an update for the people going to a huddl.
  Sent to everyone with an RSVP except its writer. Activity category.

  Payload keys: `"huddl_id"`, `"huddl_title"`, `"group_name"`, `"group_slug"` and
  `"update_id"`. `Huddlz.Notifications.UpdateReference` adds `"update_body"` and the
  writer's current `"author_name"` as the email is sent.
  """

  @behaviour Huddlz.Notifications.Sender

  import Huddlz.Notifications.Sender

  alias Huddlz.Notifications.Senders.Urls

  @impl true
  def build(user, payload) do
    huddl = text(payload, "huddl_title", "a huddl")
    author = text(payload, "author_name", "an organizer")

    email(user, :organizer_update, %{
      subject: "#{huddl}: update from #{author}",
      kicker: "Update · #{text(payload, "group_name", "your group")}",
      title: "#{author} wrote about #{huddl}",
      paragraphs: payload |> text("update_body", "") |> String.split(~r/\R+/u, trim: true),
      action: {"Open the huddl", Urls.huddl_url(payload)},
      aside: "Replies to this email don't reach the organizers."
    })
  end
end
