defmodule Huddlz.Notifications.SeriesReference do
  @moduledoc "Resolves queued and inbox series references through the recipient's current huddl access."

  require Ash.Query

  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.Changes.NotifyMeaningfulUpdate

  @triggers [:huddl_series_updated, :recurring_huddl_generation_failed]

  def resolve_many(messages, user) do
    ids =
      for {trigger, payload} <- messages,
          trigger in @triggers,
          entry <- [payload | List.wrap(payload["calendar_huddlz"])],
          {:ok, id} <- [Ecto.UUID.cast(entry["huddl_id"])],
          uniq: true,
          do: id

    huddlz = visible_huddlz(ids, user)
    Enum.map(messages, &resolve(&1, huddlz))
  end

  defp visible_huddlz([], _user), do: %{}

  defp visible_huddlz(ids, user) do
    Huddl
    |> Ash.Query.filter(id in ^ids)
    |> Ash.Query.load([:in_series, :group])
    |> Ash.read!(actor: user)
    |> Enum.reject(&is_nil(&1.group))
    |> Map.new(&{&1.id, &1})
  end

  defp resolve({trigger, payload}, huddlz) when trigger in @triggers do
    case huddlz[payload["huddl_id"]] do
      nil -> :unavailable
      huddl -> resolve_target(trigger, payload, huddl, huddlz)
    end
  end

  defp resolve(message, _huddlz), do: message

  defp resolve_target(:recurring_huddl_generation_failed = trigger, payload, huddl, _huddlz) do
    if same_series?(huddl, payload), do: {trigger, payload}, else: :unavailable
  end

  defp resolve_target(:huddl_series_updated, payload, huddl, huddlz) do
    dates = List.wrap(payload["calendar_huddlz"])
    fields = Map.get(payload, "changed_fields", [])

    if same_series?(huddl, payload) do
      calendars =
        for date <- dates,
            %Huddl{in_series: true} = current <- [huddlz[date["huddl_id"]]],
            current.huddl_template_id == huddl.huddl_template_id,
            do: date

      {:huddl_series_updated, Map.put(payload, "calendar_huddlz", calendars)}
    else
      ordinary = NotifyMeaningfulUpdate.payload(huddl, huddl.group, fields -- ["schedule"])
      attach? = Enum.any?(dates, &(&1["huddl_id"] == huddl.id))
      {:huddl_updated, Map.put(ordinary, "attach_calendar", attach?)}
    end
  end

  # Older messages only identify the organizer's group and the target huddl.
  defp same_series?(%{in_series: true} = huddl, %{"series_id" => id}),
    do: huddl.huddl_template_id == id

  defp same_series?(%{in_series: true} = huddl, payload),
    do: to_string(huddl.group.slug) == payload["group_slug"]

  defp same_series?(_huddl, _payload), do: false
end
