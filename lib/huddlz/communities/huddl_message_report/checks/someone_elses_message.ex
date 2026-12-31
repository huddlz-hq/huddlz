defmodule Huddlz.Communities.HuddlMessageReport.Checks.SomeoneElsesMessage do
  @moduledoc "Whether the reporter can read the message, and didn't write it."
  use Ash.Policy.SimpleCheck

  alias Huddlz.Communities

  @impl true
  def describe(_opts), do: "the message is someone else's"

  @impl true
  def match?(%{id: actor_id} = actor, %{changeset: changeset}, _opts) do
    message_id = Ash.Changeset.get_attribute(changeset, :message_id)

    case Communities.get_huddl_message(message_id, actor: actor) do
      {:ok, %{author_id: author_id}} -> author_id != actor_id
      _ -> false
    end
  end

  def match?(_actor, _context, _opts), do: false
end
