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
  def huddl(huddl, details \\ []) do
    Enum.into(details, base(huddl), fn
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
