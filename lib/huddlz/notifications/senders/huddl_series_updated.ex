defmodule Huddlz.Notifications.Senders.HuddlSeriesUpdated do
  @moduledoc """
  Sender for C4: a recurring series the recipient attends was updated.

  Activity category — preferences and the unsubscribe footer apply.
  Updated `.ics` files for the recipient's upcoming RSVPs are attached
  when the payload lists them.

  Required payload keys:

    * `"huddl_id"`, `"huddl_title"`, `"starts_at_iso"`, `"group_name"`,
      `"group_slug"`, `"changed_fields"`.

  Optional: `"calendar_huddlz"` — the instances to attach.
  """

  @behaviour Huddlz.Notifications.Sender

  import Huddlz.Notifications.Sender

  alias Huddlz.Notifications.ICS
  alias Huddlz.Notifications.Layout
  alias Huddlz.Notifications.Senders.ChangedFields
  alias Huddlz.Notifications.Senders.Urls

  @impl true
  def build(user, payload) do
    huddl = text(payload, "huddl_title", "the next instance")
    group = text(payload, "group_name", "a group")

    email(user, :huddl_series_updated, %{
      subject: "Recurring series updated: #{huddl}",
      kicker: "Series updated · #{group}",
      title: "The #{huddl} series has been updated",
      paragraphs: [
        [
          "Hi #{user.display_name}, the recurring huddl series in ",
          {:strong, group},
          " has been updated."
        ],
        ["What changed: ", {:strong, ChangedFields.summary(payload)}, "."],
        [
          "Your next upcoming instance, ",
          {:strong, huddl},
          ", is now scheduled as below."
        ]
      ],
      facts: Layout.huddl_facts(payload),
      action: {"See the next huddl", Urls.huddl_url(payload)},
      aside: calendar_aside(payload)
    })
    |> attach_calendars(payload)
  end

  defp calendar_aside(payload) do
    base = "You will still receive the usual reminders for each huddl you are attending."

    if Map.get(payload, "calendar_huddlz", []) == [],
      do: base,
      else:
        "Updated calendar entries for your upcoming RSVPs are attached; open each one to update that date in your calendar. " <>
          base
  end

  defp attach_calendars(email, payload) do
    Enum.reduce(Map.get(payload, "calendar_huddlz", []), email, fn huddl, email ->
      {_filename, content} = ICS.updated_huddl(huddl)

      attach_calendar(email, {"huddl-#{huddl["huddl_id"]}.ics", content})
    end)
  end
end
