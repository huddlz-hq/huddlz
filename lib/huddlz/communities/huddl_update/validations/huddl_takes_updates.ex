defmodule Huddlz.Communities.HuddlUpdate.Validations.HuddlTakesUpdates do
  @moduledoc "Updates are for a published huddl that's still on, or ended within the past week."
  use Ash.Resource.Validation

  alias Huddlz.Communities.Huddl

  @impl true
  def validate(changeset, _opts, _context) do
    with id when is_binary(id) <- Ash.Changeset.get_attribute(changeset, :huddl_id),
         {:ok, huddl} <-
           Ash.get(Huddl, id,
             action: :read_for_group_lifecycle,
             load: [:takes_updates],
             authorize?: false
           ),
         false <- huddl.takes_updates do
      {:error, field: :huddl_id, message: why(huddl)}
    else
      _ -> :ok
    end
  end

  defp why(huddl) do
    cond do
      Huddl.draft?(huddl) -> "Publish this huddl before you send an update about it."
      Huddl.cancelled?(huddl) -> "This huddl was cancelled."
      true -> "Updates can be sent until a week after a huddl ends."
    end
  end
end
