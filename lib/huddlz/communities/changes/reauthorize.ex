defmodule Huddlz.Communities.Changes.Reauthorize do
  @moduledoc """
  Asks again whether the actor may do this, once `RequireActiveGroup` holds the
  group row that roster changes lock too. Someone can lose their role while the
  action waits for that lock, or while something slow runs before it.
  """
  use Ash.Resource.Change

  alias Ash.Error.Forbidden

  @impl true
  def change(changeset, _opts, _context),
    do: Ash.Changeset.before_action(changeset, &reauthorize/1)

  defp reauthorize(%{context: %{private: %{authorize?: true} = private}} = changeset) do
    if Ash.can?(changeset, private[:actor], maybe_is: false),
      do: changeset,
      else: Ash.Changeset.add_error(changeset, Forbidden.exception([]))
  end

  defp reauthorize(changeset), do: changeset
end
