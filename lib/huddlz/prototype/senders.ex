defmodule Huddlz.Prototype.Senders do
  @moduledoc "PROTOTYPE. The emails messages send, on the app's own layout."

  import Huddlz.Notifications.Sender

  alias Huddlz.Notifications.Senders.Urls

  defmodule OrganizerUpdate do
    @moduledoc false
    @behaviour Huddlz.Notifications.Sender
    @impl true
    def build(user, payload), do: Huddlz.Prototype.Senders.organizer_update(user, payload)
  end

  defmodule QuestionAsked do
    @moduledoc false
    @behaviour Huddlz.Notifications.Sender
    @impl true
    def build(user, payload), do: Huddlz.Prototype.Senders.question_asked(user, payload)
  end

  defmodule QuestionAnswered do
    @moduledoc false
    @behaviour Huddlz.Notifications.Sender
    @impl true
    def build(user, payload), do: Huddlz.Prototype.Senders.question_answered(user, payload)
  end

  defmodule StaffAlert do
    @moduledoc false
    @behaviour Huddlz.Notifications.Sender
    @impl true
    def build(user, payload), do: Huddlz.Prototype.Senders.staff_alert(user, payload)
  end

  def organizer_update(user, payload) do
    email(user, :organizer_update, %{
      subject: "#{payload["huddl_title"]}: an update from #{payload["from"]}",
      kicker: "Update · #{payload["group_name"]}",
      title: payload["huddl_title"],
      paragraphs: [
        [
          "Hi #{user.display_name}, ",
          {:strong, payload["from"]},
          " sent this to everyone going:"
        ],
        payload["text"]
      ],
      action: {"Open the huddl", Urls.huddl_url(payload)}
    })
  end

  def question_asked(user, payload) do
    email(user, :question_asked, %{
      subject: "A question about #{payload["huddl_title"]}",
      kicker: "Question · #{payload["group_name"]}",
      title: "#{payload["from"]} has a question",
      paragraphs: [
        payload["text"],
        "Only #{payload["from"]} and the organizers can read this. Any organizer can answer."
      ],
      action: {"Answer it", Urls.huddl_url(payload)}
    })
  end

  def question_answered(user, payload) do
    email(user, :question_answered, %{
      subject: "Your question about #{payload["huddl_title"]}",
      kicker: "Answer · #{payload["group_name"]}",
      title: "#{payload["from"]} answered your question",
      paragraphs: [payload["text"]],
      action: {"Open the huddl", Urls.huddl_url(payload)}
    })
  end

  def staff_alert(user, payload) do
    email(user, :staff_alert, %{
      subject: "Look at this now: it reads as #{payload["rule"]}",
      kicker: "Right away · Reports",
      title: "This reads as #{payload["rule"]}",
      paragraphs: [
        [
          {:strong, payload["who"]},
          " wrote this as a #{payload["place"]}. Nobody else has seen it."
        ],
        "“#{payload["text"]}”"
      ],
      action: {"Open Reports", HuddlzWeb.Endpoint.url() <> "/admin/reports"}
    })
  end
end
