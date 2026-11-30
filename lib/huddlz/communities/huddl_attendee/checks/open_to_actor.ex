defmodule Huddlz.Communities.HuddlAttendee.Checks.OpenToActor do
  @moduledoc """
  Check that the actor could hold a spot on the huddl today: it is open to
  everyone, or they are a member of its group. This is the rule an RSVP is
  held to.

  Holding a spot is not enough on its own to see the list. A spot can
  outlive this, for example once the huddl becomes members-only or after it
  ends and the person has left the group. The lifecycle of the huddl and of
  its group plays no part, so the list of a huddl that has ended, or whose
  group was archived, stays with the people who could see it before.
  """
  use Ash.Policy.SimpleCheck

  alias Huddlz.Communities.Huddl

  require Ash.Query

  @impl true
  def describe(_opts) do
    "the huddl is open to everyone or the actor is a member of its group"
  end

  @impl true
  def match?(%{id: actor_id}, %{query: %{arguments: %{huddl_id: huddl_id}}}, _opts),
    do: open_to?(huddl_id, actor_id)

  def match?(_actor, _context, _opts), do: false

  @doc "Whether the person could hold a spot on the huddl as things stand now."
  @spec open_to?(Ecto.UUID.t(), Ecto.UUID.t()) :: boolean()
  def open_to?(huddl_id, user_id) do
    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(
      id == ^huddl_id and
        ((is_private == false and group.is_public == true) or
           exists(group.members, id == ^user_id))
    )
    |> Ash.exists?(authorize?: false)
  end
end
