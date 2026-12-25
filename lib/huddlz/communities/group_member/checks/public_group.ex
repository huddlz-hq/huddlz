defmodule Huddlz.Communities.GroupMember.Checks.PublicGroup do
  @moduledoc """
  Check if a group is public. Used to ensure users can only join public groups.
  """

  use Ash.Policy.SimpleCheck

  @impl true
  def describe(_opts), do: "group is public"

  # Read as a visitor would: a group anyone can read is a public one.
  @impl true
  def match?(_actor, %{changeset: %{arguments: %{group_id: group_id}}}, _opts)
      when not is_nil(group_id),
      do: match?({:ok, %{is_public: true}}, Ash.get(Huddlz.Communities.Group, group_id))

  def match?(_actor, _context, _opts), do: false
end
