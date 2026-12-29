defmodule Huddlz.Communities.HuddlAttendee.Checks.HoldsOpenSpot do
  @moduledoc """
  The actor has an RSVP or waitlist spot on the huddl, and it is still open to
  them. Current members can read attendance history in their group, including
  after archival. Other readers with a spot can see attendance only on public
  huddlz in active public groups.
  """
  use Ash.Policy.SimpleCheck

  alias Huddlz.Communities.Huddl

  require Ash.Query

  @impl true
  def describe(_opts), do: "the actor holds a spot on a huddl that is open to them"

  @impl true
  def match?(%{id: actor_id}, %{query: %{arguments: %{huddl_id: huddl_id}}}, _opts),
    do: open_to([huddl_id], actor_id) != []

  def match?(_actor, _context, _opts), do: false

  @doc "Which of these huddlz the person holds a spot on that is open to them."
  @spec open_to([Ecto.UUID.t()], Ecto.UUID.t()) :: [Ecto.UUID.t()]
  def open_to(huddl_ids, user_id) do
    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(
      id in ^huddl_ids and exists(attendees, user_id == ^user_id) and
        ((is_private == false and group.is_public == true and is_nil(group.archived_at)) or
           exists(group.members, id == ^user_id))
    )
    |> Ash.Query.select([:id])
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.id)
  end
end
