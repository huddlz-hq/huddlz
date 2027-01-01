defmodule Huddlz.Notifications.Senders.HuddlCancelled do
  @moduledoc """
  Sender for C3: a huddl the recipient RSVP'd to was cancelled.

  Sent to every RSVP'd user except the actor. Transactional — a
  cancellation of plans the person made is not something to switch off,
  so there is no unsubscribe link.

  Required payload keys:

    * `"huddl_title"`, `"starts_at_iso"`, `"group_name"`, `"group_slug"`.

  Optional: `"cancellation_reason"`, `"time_zone"`, `"physical_location"`.

  The group may have closed to them since: it is archived when its owner
  deletes their account. Then the email links to all huddlz instead.
  """

  @behaviour Huddlz.Notifications.Sender

  use HuddlzWeb, :verified_routes

  import Huddlz.Notifications.Sender

  alias Huddlz.Communities
  alias Huddlz.Notifications.Footer
  alias Huddlz.Notifications.Layout
  alias Huddlz.Notifications.Senders.Urls

  @impl true
  def build(user, payload) do
    huddl = text(payload, "huddl_title", "a huddl")
    group = text(payload, "group_name", "a group")

    email(user, :huddl_cancelled, %{
      subject: "Cancelled: #{huddl}",
      kicker: "Cancelled",
      title: Layout.sentence_case("#{huddl} has been cancelled"),
      paragraphs:
        [
          [
            "Hi #{user.display_name}, ",
            {:strong, huddl},
            " with ",
            {:strong, group},
            " has been cancelled. It was scheduled for the time below."
          ]
        ] ++
          reason_paragraphs(payload) ++
          ["If you'd made plans around this, you'll want to know. Sorry for the disruption."],
      facts: Layout.huddl_facts(payload),
      action: {"Browse other huddlz", browse_url(user, payload)},
      footer: Footer.account("You're receiving this email because you had RSVP'd to this huddl.")
    })
  end

  defp browse_url(user, payload) do
    case Communities.get_by_slug(payload["group_slug"], actor: user) do
      {:ok, %{}} -> Urls.group_url(payload)
      _ -> url(~p"/discover")
    end
  end

  defp reason_paragraphs(%{"cancellation_reason" => reason})
       when is_binary(reason) and reason != "" do
    [["The organizer shared: ", {:strong, reason}]]
  end

  defp reason_paragraphs(_payload), do: []
end
