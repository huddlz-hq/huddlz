defmodule Huddlz.Notifications.Payload do
  @moduledoc """
  What a notification says about the group or huddl it concerns. A payload is
  kept on the inbox row and in the email job's arguments, which is also how
  repeats are recognized, so each trigger carries exactly the details it names.
  """

  alias Huddlz.Communities.HuddlTemplate

  @doc "The group's id, name and address."
  @spec group(struct()) :: map()
  def group(group) do
    %{"group_id" => group.id, "group_name" => to_string(group.name), "group_slug" => group.slug}
  end

  @doc """
  The huddl, its group (which must be loaded) and the attributes in `details`.
  Its start and end are carried as text, under `starts_at_iso` and `ends_at_iso`.
  """
  @spec huddl(struct(), [atom()]) :: map()
  def huddl(huddl, details \\ []), do: Map.merge(base(huddl), details(huddl, details))

  @doc "The huddl (its group must be loaded) for someone who may want to RSVP."
  @spec announcement(struct()) :: map()
  def announcement(huddl),
    do: huddl(huddl, [:starts_at, :ends_at, :time_zone, :event_type, :physical_location])

  @doc """
  A huddl for someone who had a spot and can no longer open it, as it was when
  they could: its title, its group (which must be loaded) and the attributes in
  `details`. It has no `"huddl_id"`, which only people who can open the huddl
  are sent. The group is linked while it is public, since they can join it.
  """
  @spec closed_huddl(struct(), [atom()]) :: map()
  def closed_huddl(huddl, details \\ []) do
    group = group(huddl.group)
    group = if huddl.group.is_public, do: group, else: Map.take(group, ["group_name"])

    huddl
    |> details(details)
    |> Map.merge(group)
    |> Map.put("closed_huddl", to_string(huddl.title))
  end

  defp details(huddl, details) do
    Map.new(details, fn
      at when at in [:starts_at, :ends_at] ->
        {"#{at}_iso", huddl |> Map.fetch!(at) |> DateTime.to_iso8601()}

      :event_type ->
        {"event_type", to_string(huddl.event_type)}

      attribute ->
        {to_string(attribute), Map.fetch!(huddl, attribute)}
    end)
  end

  @doc "How often a series repeats and the last day it can."
  @spec series(struct()) :: map()
  def series(series) do
    %{
      "repeats" => to_string(HuddlTemplate.cadence(series)),
      "repeat_until_iso" => DateTime.to_iso8601(series.repeat_until)
    }
  end

  defp base(huddl) do
    %{
      "huddl_id" => huddl.id,
      "huddl_title" => to_string(huddl.title),
      "group_name" => to_string(huddl.group.name),
      "group_slug" => to_string(huddl.group.slug)
    }
  end
end
