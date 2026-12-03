defmodule Huddlz.Communities.GroupMember.Actions.RemoveMemberByIds do
  @moduledoc "Look up a visible roster entry by group and user, then apply the removal policy."

  use Ash.Resource.Actions.Implementation

  alias Huddlz.Communities.GroupMember

  @impl true
  def run(input, _opts, %{actor: actor}) do
    opts = [actor: actor, context: input.context, authorize?: true]

    with {:ok, member} <- Ash.get(GroupMember, input.arguments, [action: :read_roster] ++ opts) do
      member
      |> Ash.Changeset.for_destroy(:remove_member, input.arguments, opts)
      |> Ash.destroy(return_destroyed?: true)
    end
  end
end
