defmodule Huddlz.Notifications.Push.Message do
  @moduledoc """
  What a phone shows for a notification, and what it opens when tapped.

  Most copy is the inbox's own, from `Huddlz.Notifications.Summary`. The
  inbox is read long after the fact, so it avoids words like "tomorrow"; a
  push arrives in the moment, so reminders and promotions speak of now.

  `opens` names one destination: a huddl or a group the app has a page for,
  or a `url` on the website for what the app cannot do yet. It is empty when
  there is nothing useful to open, and the app just comes forward.
  """

  alias Huddlz.Notifications.DateTimeFormatter
  alias Huddlz.Notifications.Summary
  alias Huddlz.Notifications.Triggers
  alias HuddlzWeb.Endpoint

  @enforce_keys [:title, :body]
  defstruct [:title, :body, :thread, :expires_at, opens: %{}]

  @type t :: %__MODULE__{
          title: String.t(),
          body: String.t(),
          thread: String.t() | nil,
          expires_at: DateTime.t() | nil,
          opens: %{optional(:huddl_id | :group_id | :url) => String.t()}
        }

  # The app has no page for these, or the person can no longer open it.
  @opens_nothing [:account_role_changed, :group_member_removed, :group_archived]
  @opens_website [
    :account_reported,
    :group_invitation,
    :message_reported,
    :social_connection_stopped,
    :words_held
  ]

  # As much as a phone would show, in characters, and what Apple's limit of
  # 4096 bytes for everything leaves room for. Some emoji take 20 bytes or more.
  @title_limits {120, 1000}
  @body_limits {300, 2500}

  @spec build(Triggers.t(), map(), DateTime.t()) :: t()
  def build(trigger, payload, now \\ DateTime.utc_now()) do
    {title, body} = words(trigger, payload, now)

    %__MODULE__{
      title: clip(title, @title_limits),
      body: clip(body, @body_limits),
      thread: payload["huddl_id"] || payload["group_id"],
      expires_at: expires_at(trigger, payload),
      opens: opens(trigger, payload)
    }
  end

  # With nothing to add, the title already says it all: it becomes the
  # sentence, under the name of the group it happened in.
  defp words(trigger, payload, now) do
    summary = Summary.summarize(trigger, payload)
    title = headline(trigger, payload, now) || summary.title

    case details(trigger, payload, summary.description) do
      nil -> {payload["group_name"] || "huddlz", title}
      details -> {title, details}
    end
  end

  defp headline({:huddl_reminder, _minutes}, %{"huddl_title" => huddl} = payload, now) do
    {lead, _starts} = DateTimeFormatter.countdown(starts_at(payload), payload["time_zone"], now)
    "#{lead}: #{huddl}"
  end

  defp headline(:waitlist_promoted, %{"huddl_title" => huddl}, _now), do: "You're in: #{huddl}"
  defp headline(_trigger, _payload, _now), do: nil

  # The inbox gives these a date alone. A phone has room for the time as well.
  defp details(trigger, payload, _description)
       when trigger in [:huddl_new, :rsvp_confirmation] or is_tuple(trigger),
       do: when_and_who(payload)

  defp details(:waitlist_promoted, payload, _description),
    do: "A spot opened up. #{when_and_who(payload)}"

  defp details(_trigger, payload, description), do: description || when_and_who(payload)

  defp when_and_who(%{"starts_at_iso" => iso} = payload) do
    zone = DateTimeFormatter.time_zone_from_payload(payload)

    [
      DateTimeFormatter.format_starts_at_iso(iso, zone),
      DateTimeFormatter.every(payload),
      payload["group_name"]
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" · ")
  end

  defp when_and_who(_payload), do: nil

  # What goes out ahead of a huddl is no use once it has started.
  defp expires_at(trigger, payload) when is_tuple(trigger), do: starts_at(payload)
  defp expires_at(_trigger, _payload), do: nil

  defp starts_at(%{"starts_at_iso" => iso}) do
    {:ok, starts_at, _offset} = DateTime.from_iso8601(iso)
    starts_at
  end

  defp opens(trigger, _payload) when trigger in @opens_nothing, do: %{}

  defp opens(trigger, payload) when trigger in @opens_website do
    case Summary.summarize(trigger, payload).source_url do
      nil -> %{}
      path -> %{url: Endpoint.url() <> path}
    end
  end

  defp opens(:group_join_suggestion, %{"group_id" => id}), do: %{group_id: id}
  defp opens(_trigger, %{"huddl_id" => id}), do: %{huddl_id: id}
  defp opens(_trigger, %{"group_id" => id}), do: %{group_id: id}
  defp opens(_trigger, _payload), do: %{}

  defp clip(text, {characters, bytes}) do
    if String.length(text) <= characters and size(text) <= bytes,
      do: text,
      else: keep(String.graphemes(text), characters - 1, bytes - size("…")) <> "…"
  end

  defp keep([first | rest], characters, bytes) when characters > 0 do
    left = bytes - size(first)
    if left >= 0, do: first <> keep(rest, characters - 1, left), else: ""
  end

  defp keep(_graphemes, _characters, _bytes), do: ""

  # In the payload, where a quote takes two bytes.
  defp size(text), do: byte_size(Jason.encode!(text)) - 2
end
