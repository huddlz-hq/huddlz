defmodule Huddlz.Communities.HuddlMessageReport.Checks.ForOrganizers do
  @moduledoc """
  Whether a report is one for the group's organizers: the reporter can read the
  message, and neither they nor an organizer wrote it.
  """
  use Ash.Policy.SimpleCheck

  alias Huddlz.Communities

  @impl true
  def describe(_opts), do: "the message is someone else's, and not an organizer's"

  @impl true
  def match?(%{id: actor_id} = actor, %{changeset: changeset}, _opts) do
    message_id = Ash.Changeset.get_attribute(changeset, :message_id)

    case Communities.get_huddl_message(message_id, load: [:by_organizer], actor: actor) do
      {:ok, %{by_organizer: false, author_id: author_id}} -> author_id != actor_id
      _ -> false
    end
  end

  def match?(_actor, _context, _opts), do: false
end
