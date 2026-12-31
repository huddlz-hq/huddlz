defmodule Huddlz.Communities.HuddlMessage.Checks.ChatOpenToActor do
  @moduledoc "Whether the actor can read the chat of the huddl a new message names."
  use Ash.Policy.SimpleCheck

  alias Huddlz.Communities

  @impl true
  def describe(_opts), do: "the huddl's chat is open to the actor"

  @impl true
  def match?(%{id: _} = actor, %{changeset: changeset}, _opts) do
    huddl_id = Ash.Changeset.get_attribute(changeset, :huddl_id)

    match?(
      {:ok, %{chat_visible: true}},
      Communities.get_huddl(huddl_id, load: [:chat_visible], actor: actor)
    )
  end

  def match?(_actor, _context, _opts), do: false
end
