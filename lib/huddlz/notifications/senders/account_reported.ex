defmodule Huddlz.Notifications.Senders.AccountReported do
  @moduledoc """
  Sender for G2: someone reported an account. Sent to every administrator.
  Transactional.

  Payload keys: `"report_id"` and `"reason"`, what the reporter said is wrong. Who
  reported whom, and any words, are left for the report itself.
  """

  @behaviour Huddlz.Notifications.Sender

  use HuddlzWeb, :verified_routes

  import Huddlz.Notifications.Sender

  alias Huddlz.Notifications.Footer

  @impl true
  def build(user, payload) do
    reason = text(payload, "reason", "Something else")

    email(user, :account_reported, %{
      subject: "An account was reported: #{reason}",
      kicker: "Reports",
      title: "Someone reported an account",
      paragraphs: [
        ["What's wrong: ", {:strong, reason}, "."],
        "Read the report and decide whether anything more is needed."
      ],
      action: {"Open the report", url(~p"/admin/reports?#{[review: payload["report_id"]]}")},
      footer: Footer.account("You're receiving this email because you're a huddlz administrator.")
    })
  end
end
