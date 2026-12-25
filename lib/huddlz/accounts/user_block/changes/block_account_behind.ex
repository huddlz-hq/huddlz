defmodule Huddlz.Accounts.UserBlock.Changes.BlockAccountBehind do
  @moduledoc """
  Blocks whoever owns the named group or organized the named huddl, which
  the actor must be able to see. Nobody blocks themselves.
  """

  use Ash.Resource.Change

  alias Ash.Changeset
  alias Huddlz.Accounts.AccountBehind

  @impl true
  def change(changeset, opts, %{actor: actor}) do
    actor_id = actor && actor.id
    field = opts[:argument]

    case AccountBehind.fetch(opts[:source], Changeset.get_argument(changeset, field), actor) do
      {:ok, ^actor_id} ->
        Changeset.add_error(changeset, field: field, message: opts[:own_message])

      {:ok, account_id} ->
        Changeset.force_change_attribute(changeset, :blocked_user_id, account_id)

      :error ->
        Changeset.add_error(changeset, field: field, message: opts[:missing_message])
    end
  end
end
