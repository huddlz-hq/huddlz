defmodule Huddlz.Accounts.EmailChangeDelivery do
  @moduledoc "Delivers approval mail to the exact inbox captured by the request."
  use Oban.Worker, queue: :notifications, max_attempts: 5

  alias Huddlz.Notifications.{Footer, JobMail, Layout}

  @impl true
  def perform(job) do
    with :ok <- JobMail.prepare(job), do: deliver(job)
  end

  defp deliver(%Oban.Job{args: args} = job) do
    url = HuddlzWeb.Endpoint.url() <> "/email-change/" <> args["token"]

    email =
      Layout.email(%{
        to: args["to"],
        subject: "Approve your huddlz email change",
        title: "Approve your email change",
        paragraphs: [
          "A change was requested from #{args["old_email"]} to #{args["new_email"]}.",
          "Both inboxes must approve. Until then, your current sign-in and recovery address stays the same. This request expires after three days.",
          [
            "If you did not request this, ",
            {:link, "report and cancel this request", url},
            " and secure your account."
          ]
        ],
        action: {"Review email change", url},
        footer: Footer.account()
      })

    case JobMail.deliver(email, job) do
      {:ok, _} -> :ok
      other -> other
    end
  end
end
