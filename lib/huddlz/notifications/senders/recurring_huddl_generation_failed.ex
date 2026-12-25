defmodule Huddlz.Notifications.Senders.RecurringHuddlGenerationFailed do
  @moduledoc """
  Sender for C5: the recurring dates for a series could not all be
  generated. Sent to the organizer who saved it. Transactional.

  Payload keys: `"huddl_id"`, `"huddl_title"`, `"group_name"`, `"group_slug"`.
  """

  @behaviour Huddlz.Notifications.Sender

  import Huddlz.Notifications.Sender

  alias Huddlz.Notifications.Footer
  alias Huddlz.Notifications.Senders.Urls

  @impl true
  def build(user, payload) do
    huddl = text(payload, "huddl_title", "your recurring huddl")
    group = text(payload, "group_name", "your group")

    email(user, :recurring_huddl_generation_failed, %{
      subject: "Recurring dates need attention: #{huddl}",
      kicker: "Needs attention",
      title: "Some recurring dates could not be created",
      paragraphs: [
        [
          "Hi #{user.display_name}, we couldn't generate all recurring dates for ",
          {:strong, huddl},
          " in ",
          {:strong, group},
          "."
        ],
        "The original huddl is still available. Review it, then save the series again to retry."
      ],
      action: {"Review the huddl", Urls.huddl_url(payload)},
      footer: Footer.account("You're receiving this email because you organize this huddl.")
    })
  end
end
