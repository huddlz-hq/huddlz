defmodule Huddlz.Communities.Huddl.CopyDefaults do
  @moduledoc "Details and schedule values a new huddl inherits from its source."

  @copied_attributes [
    :title,
    :description,
    :event_type,
    :group_location_id,
    :virtual_link,
    :is_private,
    :thumbnail_url,
    :max_attendees
  ]
  @where [:event_type, :group_location_id, :virtual_link]

  def attributes(source), do: Map.take(source, @copied_attributes)

  @doc """
  The details, out of those a huddl inherits, that the changeset changes. Where a
  huddl is held counts as one detail, as each part only makes sense with the others.
  """
  def changed(changeset) do
    changed = Enum.filter(@copied_attributes, &Ash.Changeset.changing_attribute?(changeset, &1))
    if Enum.any?(changed, &(&1 in @where)), do: Enum.uniq(@where ++ changed), else: changed
  end

  def duration_minutes(source), do: DateTime.diff(source.ends_at, source.starts_at, :minute)

  def local_start_time(source) do
    source.starts_at
    |> DateTime.shift_zone!(source.time_zone)
    |> DateTime.to_time()
  end
end
