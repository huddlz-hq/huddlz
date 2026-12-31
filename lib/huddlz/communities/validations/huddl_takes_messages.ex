defmodule Huddlz.Communities.Validations.HuddlTakesMessages do
  @moduledoc """
  Updates and chat messages are for a published huddl that's still on, or ended
  within the past week.
  """
  use Ash.Resource.Validation

  alias Huddlz.Communities.Huddl

  @impl true
  def validate(changeset, _opts, _context) do
    with id when is_binary(id) <- Ash.Changeset.get_attribute(changeset, :huddl_id),
         {:ok, huddl} <-
           Ash.get(Huddl, id,
             action: :read_for_group_lifecycle,
             load: [:takes_messages],
             authorize?: false
           ),
         false <- huddl.takes_messages do
      {:error, field: :huddl_id, message: why(huddl)}
    else
      _ -> :ok
    end
  end

  defp why(huddl) do
    cond do
      Huddl.draft?(huddl) -> "Publish this huddl before you write about it."
      Huddl.cancelled?(huddl) -> "This huddl was cancelled."
      true -> "This huddl ended more than a week ago."
    end
  end
end
