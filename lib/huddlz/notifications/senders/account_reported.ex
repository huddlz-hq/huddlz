defmodule Huddlz.Notifications.Senders.AccountReported do
  @moduledoc """
  Sender for G2: someone reported an account. Sent to every administrator.
  Transactional.

  Payload keys: `"report_id"`, `"reason"`, what the reporter said is wrong, and
  `"paused_by"`, how many people it took when the report paused the account's chat.
  Who reported whom, and any words, are left for the report itself.
  """

  @behaviour Huddlz.Notifications.Sender

  import Huddlz.Notifications.Sender

  alias Huddlz.Notifications.Footer
  alias Huddlz.Notifications.Senders.Urls

  @impl true
  def build(user, payload) do
    reason = text(payload, "reason", "Something else")

    email(
      user,
      :account_reported,
      Map.merge(words(payload, reason), %{
        kicker: "Reports",
        action: {"Open the report", Urls.report_url(payload)},
        footer:
          Footer.account("You're receiving this email because you're a huddlz administrator.")
      })
    )
  end

  defp words(%{"paused_by" => count}, reason) do
    %{
      subject: "Chat paused after #{count} people reported: #{reason}",
      title: "#{count} people reported an account",
      paragraphs: [
        "Its chat messages are hidden, and it can't write new ones until you decide.",
        ["The latest report says: ", {:strong, reason}, "."],
        "Suspend the account, or mark the reports handled to bring its messages back."
      ]
    }
  end

  defp words(_payload, reason) do
    %{
      subject: "An account was reported: #{reason}",
      title: "Someone reported an account",
      paragraphs: [
        ["What's wrong: ", {:strong, reason}, "."],
        "Read the report and decide whether anything more is needed."
      ]
    }
  end
end
