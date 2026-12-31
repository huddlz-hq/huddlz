defmodule Huddlz.Notifications.Senders.HuddlNew do
  @moduledoc """
  Sender for C1: a new huddl was scheduled in a group the recipient
  belongs to, or more dates were added to a series there.

  Sent to every member of the group when it is published, except whoever
  published or created it. Activity category — preferences and the
  unsubscribe footer apply.

  Required payload keys:

    * `"huddl_id"` — UUID, used to link to the huddl page.
    * `"huddl_title"` — display title.
    * `"starts_at_iso"` — ISO-8601 string of when it starts.
    * `"group_name"` — host group's display name.
    * `"group_slug"` — host group's slug, used to build the huddl URL.

  Optional: `"ends_at_iso"`, `"time_zone"`, `"physical_location"` and
  `"event_type"` fill in the facts block. `"repeats"` and `"repeat_until_iso"`
  say how a new series repeats, and `"more_dates"` how many dates were added to
  one, of which the huddl is the first.
  """

  @behaviour Huddlz.Notifications.Sender

  import Huddlz.Notifications.Sender

  alias Huddlz.Notifications.DateTimeFormatter
  alias Huddlz.Notifications.Layout
  alias Huddlz.Notifications.Senders.Urls

  @impl true
  def build(user, payload) do
    huddl = text(payload, "huddl_title", "a new huddl")
    group = text(payload, "group_name", "a group")
    {news, sentences} = news(payload)

    email(user, :huddl_new, %{
      subject: "#{news} in #{group}: #{huddl}",
      kicker: "#{news} · #{group}",
      title: Layout.sentence_case(huddl),
      paragraphs: [
        [
          "Hi #{user.display_name}, ",
          {:strong, group},
          " just #{sentences}"
        ]
      ],
      facts: Layout.huddl_facts(payload),
      action: {"See the huddl and RSVP", Urls.huddl_url(payload)}
    })
  end

  defp news(%{"more_dates" => 1}),
    do: {"1 more date", "added 1 more date. RSVP if you can make it."}

  defp news(%{"more_dates" => count}) do
    {"#{count} more dates",
     "added #{count} more dates, starting with this one. RSVP for the dates you can make."}
  end

  defp news(%{"repeats" => _, "repeat_until_iso" => until} = payload) do
    {"New huddl",
     "scheduled a new huddl. It repeats #{DateTimeFormatter.every(payload)} until " <>
       "#{DateTimeFormatter.format_date_iso(until)}. RSVP for the dates you can make."}
  end

  defp news(_payload), do: {"New huddl", "scheduled a new huddl. RSVP if you can make it."}
end
