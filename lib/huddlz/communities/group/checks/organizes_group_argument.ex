defmodule Huddlz.Communities.Group.Checks.OrganizesGroupArgument do
  @moduledoc """
  Authorizes an action whose `group_id` argument names a group the actor owns
  or organizes, archived or not. Such an action has no record to write an
  expression policy against, so the lookup happens here.
  """
  use Ash.Policy.SimpleCheck

  alias Huddlz.Communities.GroupRoles

  @impl true
  def describe(_opts), do: "actor owns or organizes the group named by group_id"

  @impl true
  def match?(actor, %{subject: %{arguments: %{group_id: group_id}}}, _opts),
    do: GroupRoles.owns_or_organizes?(actor, group_id, :read_with_archived)

  def match?(_actor, _context, _opts), do: false
end
