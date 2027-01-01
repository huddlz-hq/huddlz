defmodule Huddlz.Outside.Checks.PublicHuddl do
  @moduledoc """
  Whether anyone can open the huddl, which is what puts it on the map Outside.
  """

  use Ash.Policy.SimpleCheck

  @impl true
  def describe(_opts), do: "anyone can open the huddl"

  # Read as a visitor would.
  @impl true
  def match?(_actor, %{changeset: %{arguments: %{huddl_id: huddl_id}}}, _opts)
      when not is_nil(huddl_id),
      do: match?({:ok, %{}}, Huddlz.Communities.get_huddl(huddl_id, actor: nil))

  def match?(_actor, _context, _opts), do: false
end
