defmodule Huddlz.Communities.Huddl.Changes.DefaultTimeZoneFromGroup do
  @moduledoc """
  Gives a virtual huddl its group's time zone, or its recurring template's.
  An existing virtual huddl keeps its zone when the group moves.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Huddlz.Communities.Group
  alias Huddlz.Communities.HuddlTemplate

  @impl true
  def change(changeset, _opts, _context) do
    if derive_time_zone?(changeset) do
      put_authoritative_time_zone(changeset)
    else
      changeset
    end
  end

  defp derive_time_zone?(changeset) do
    Ash.Changeset.get_attribute(changeset, :event_type) == :virtual
  end

  defp put_authoritative_time_zone(changeset) do
    cond do
      preserve_existing_virtual_zone?(changeset) ->
        Ash.Changeset.force_change_attribute(changeset, :time_zone, changeset.data.time_zone)

      template_id = Ash.Changeset.get_attribute(changeset, :huddl_template_id) ->
        put_template_time_zone(changeset, template_id)

      true ->
        put_group_time_zone(changeset)
    end
  end

  defp preserve_existing_virtual_zone?(%{action_type: :update} = changeset) do
    not Ash.Changeset.changing_attribute?(changeset, :event_type)
  end

  defp preserve_existing_virtual_zone?(_changeset), do: false

  defp put_group_time_zone(changeset) do
    case group_for(changeset) do
      %{time_zone: time_zone} when is_binary(time_zone) ->
        Ash.Changeset.force_change_attribute(changeset, :time_zone, time_zone)

      _group ->
        Ash.Changeset.add_error(changeset,
          field: :group_id,
          message: "group time zone could not be loaded"
        )
    end
  end

  defp put_template_time_zone(changeset, template_id) do
    group_id = Ash.Changeset.get_attribute(changeset, :group_id)

    query =
      HuddlTemplate
      |> Ash.Query.filter(id == ^template_id and home_group_id == ^group_id)

    case Ash.read_one(query, authorize?: false) do
      {:ok, %{time_zone: time_zone}} when is_binary(time_zone) ->
        Ash.Changeset.force_change_attribute(changeset, :time_zone, time_zone)

      # No such series in this huddl's group.
      {:ok, nil} ->
        put_group_time_zone(changeset)

      _error ->
        Ash.Changeset.add_error(changeset,
          field: :huddl_template_id,
          message: "recurring schedule time zone could not be loaded"
        )
    end
  end

  defp group_for(changeset) do
    group_id = Ash.Changeset.get_attribute(changeset, :group_id)

    case Ash.get(Group, group_id, authorize?: false) do
      {:ok, group} -> group
      _error -> nil
    end
  end
end
