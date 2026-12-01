defmodule Huddlz.Communities.HuddlAttendee.Checks.OpenToActor do
  @moduledoc """
  Current members can read attendance history in their group, including after
  archival. Other readers with a spot can see attendance only on public
  huddlz in active public groups.
  """
  use Ash.Policy.SimpleCheck

  alias Huddlz.Communities.Huddl

  require Ash.Query

  @impl true
  def describe(_opts) do
    "the huddl is open to everyone or the actor is a member of its group"
  end

  @impl true
  def match?(%{id: actor_id}, %{query: %{arguments: %{huddl_id: huddl_id}}}, _opts) do
    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(
      id == ^huddl_id and
        ((is_private == false and group.is_public == true and is_nil(group.archived_at)) or
           exists(group.members, id == ^actor_id))
    )
    |> Ash.exists?(authorize?: false)
  end

  def match?(_actor, _context, _opts), do: false
end
