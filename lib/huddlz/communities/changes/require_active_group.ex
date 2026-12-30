defmodule Huddlz.Communities.Changes.RequireActiveGroup do
  @moduledoc "Locks the parent group so new activity cannot race group archival."
  use Ash.Resource.Change

  alias Huddlz.Communities.{Group, GroupLock, Huddl}

  @impl true
  def change(changeset, _, _) do
    Ash.Changeset.before_action(changeset, &require_active/1, prepend?: true)
  end

  @doc "The group a changeset is about, by its own id, its group's or its huddl's."
  @spec parent_group_id(Ash.Changeset.t()) :: {:ok, Ecto.UUID.t() | nil} | {:error, term()}
  def parent_group_id(%{resource: Group, data: %{id: id}}), do: {:ok, id}

  def parent_group_id(changeset) do
    group_id = value(changeset, :group_id)
    huddl_id = value(changeset, :huddl_id)

    cond do
      group_id ->
        {:ok, group_id}

      huddl_id ->
        with {:ok, huddl} <-
               Ash.get(Huddl, huddl_id, action: :read_for_group_lifecycle, authorize?: false) do
          {:ok, huddl.group_id}
        end

      true ->
        {:ok, nil}
    end
  end

  defp value(changeset, field),
    do:
      Ash.Changeset.get_argument(changeset, field) ||
        Ash.Changeset.get_attribute(changeset, field)

  defp require_active(changeset) do
    case parent_group_id(changeset) do
      {:ok, group_id} -> require_active_group(changeset, group_id)
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  defp require_active_group(changeset, nil), do: changeset

  defp require_active_group(changeset, id) do
    if Group.active?(GroupLock.hold(id)) do
      changeset
    else
      Ash.Changeset.add_error(changeset,
        field: :base,
        message: "This group is archived or unavailable. Restore it before making changes."
      )
    end
  end
end
