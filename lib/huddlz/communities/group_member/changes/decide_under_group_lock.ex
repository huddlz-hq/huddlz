defmodule Huddlz.Communities.GroupMember.Changes.DecideUnderGroupLock do
  @moduledoc """
  Decides a removal or a role change again once the group is locked.

  The caller is authorized before any lock is held, on the membership and the
  roles as they were read. Another change to the same roster may commit
  before the caller's own write: the member is promoted while an organizer is
  removing them, or the owner hands the group over while changing a role.
  Every roster change takes the group's row lock first
  (`RequireActiveGroup`), so the membership read under that lock is the one
  the policy has to hold for.

  Use with `RequireActiveGroup`, which always runs first.
  """
  use Ash.Resource.Change

  alias Ash.Error.Forbidden
  alias Huddlz.Communities.GroupMember

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      # Read when the action runs: a caller may only name the actor then.
      case changeset.context[:private] do
        %{authorize?: true} = private -> decide(changeset, private[:actor])
        # Trusted internal callers are not being authorized in the first place.
        _unauthorized -> changeset
      end
    end)
  end

  defp decide(changeset, actor) do
    case Ash.get(GroupMember, changeset.data.id,
           authorize?: false,
           lock: :for_update,
           not_found_error?: false
         ) do
      {:ok, %GroupMember{} = current} -> decide(changeset, current, actor)
      {:ok, nil} -> Ash.Changeset.add_error(changeset, "This person is no longer in the group.")
      {:error, error} -> Ash.Changeset.add_error(changeset, error)
    end
  end

  defp decide(changeset, current, actor) do
    if Ash.can?({current, changeset.action.name, changeset.params}, actor) do
      onto(changeset, current)
    else
      Ash.Changeset.add_error(changeset, Forbidden.exception([]))
    end
  end

  # What the caller asked for is applied to the membership as it stands now.
  # A value that matched the row the caller loaded was dropped as no change
  # when the changeset was built, and may be a change against this one.
  defp onto(changeset, current) do
    asked =
      for attribute <- changeset.action.accept || [],
          asked_for?(changeset.params, attribute),
          do: {attribute, Ash.Changeset.get_attribute(changeset, attribute)}

    Enum.reduce(asked, %{changeset | data: current}, fn {attribute, value}, changeset ->
      Ash.Changeset.force_change_attribute(changeset, attribute, value)
    end)
  end

  defp asked_for?(params, attribute) do
    Map.has_key?(params, attribute) or Map.has_key?(params, to_string(attribute))
  end
end
