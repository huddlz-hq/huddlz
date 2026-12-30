defmodule Huddlz.Communities.Changes.Reauthorize do
  @moduledoc """
  Asks again whether the actor may do this, once `RequireActiveGroup` holds the
  group row that roster changes lock too. Someone can lose their role while the
  action waits for that lock, or while something slow runs before it.

  Someone who leaves the group locks their own membership and barely the group, so
  the actor's membership is held too: leaving either finishes first, and is seen, or
  waits for this.
  """
  use Ash.Resource.Change

  alias Ash.Error.Forbidden
  alias Huddlz.Communities.Changes.RequireActiveGroup
  alias Huddlz.Communities.GroupMember

  require Ash.Query

  @impl true
  def change(changeset, _opts, _context),
    do: Ash.Changeset.before_action(changeset, &reauthorize/1)

  defp reauthorize(%{context: %{private: %{authorize?: true} = private}} = changeset) do
    hold_membership(changeset, private[:actor])

    if Ash.can?(changeset, private[:actor], maybe_is: false),
      do: changeset,
      else: Ash.Changeset.add_error(changeset, Forbidden.exception([]))
  end

  defp reauthorize(changeset), do: changeset

  defp hold_membership(changeset, %{id: actor_id}) do
    with {:ok, group_id} when is_binary(group_id) <-
           RequireActiveGroup.parent_group_id(changeset) do
      GroupMember
      |> Ash.Query.filter(group_id == ^group_id and user_id == ^actor_id)
      |> Ash.Query.select(:id)
      |> Ash.Query.lock("FOR KEY SHARE")
      |> Ash.read!(authorize?: false)
    end
  end

  defp hold_membership(_changeset, nil), do: nil
end
