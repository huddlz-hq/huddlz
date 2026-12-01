defmodule Huddlz.Communities.HuddlPhoto.Checks.CanSharePhoto do
  @moduledoc "Checks gallery access on the target huddl before a photo exists."
  use Ash.Policy.SimpleCheck

  alias Huddlz.Communities.Huddl
  require Ash.Query

  @impl true
  def describe(_opts), do: "the actor can open the huddl's gallery"

  @impl true
  def match?(%{id: _} = actor, %{changeset: %Ash.Changeset{} = changeset}, _opts) do
    huddl_id = Ash.Changeset.get_attribute(changeset, :huddl_id)

    Huddl
    |> Ash.Query.for_read(:read, %{}, actor: actor)
    |> Ash.Query.filter(id == ^huddl_id and gallery_visible)
    |> Ash.exists?(actor: actor)
  end

  def match?(_actor, _context, _opts), do: false
end
