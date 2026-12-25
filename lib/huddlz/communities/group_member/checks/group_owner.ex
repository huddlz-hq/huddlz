defmodule Huddlz.Communities.GroupMember.Checks.GroupOwner do
  @moduledoc """
  Custom Ash policy check to authorize :add_member if the actor is the owner of the group.
  """

  use Ash.Policy.SimpleCheck

  alias Huddlz.Communities.Group

  @impl true
  def describe(_opts), do: "actor is the owner of the group"

  @impl true
  def match?(%{id: id} = actor, %{subject: %{arguments: %{group_id: group_id}}}, _opts)
      when is_binary(group_id),
      do: match?({:ok, %{owner_id: ^id}}, Ash.get(Group, group_id, actor: actor))

  def match?(_actor, _params, _opts), do: false
end
