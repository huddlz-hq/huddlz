defmodule Huddlz.Communities.Checks.OrganizesGroup do
  @moduledoc """
  The records of groups the actor owns or organizes. A read is narrowed to
  them, and a caller without an actor is refused.
  """
  use Ash.Policy.FilterCheck

  @impl true
  def describe(_opts), do: "actor owns or organizes the group"

  @impl true
  def filter(_actor, _authorizer, _opts) do
    expr(
      group.owner_id == ^actor(:id) or
        exists(group.group_members, user_id == ^actor(:id) and role == :organizer)
    )
  end
end
