defmodule Huddlz.Communities.GroupMember.Changes.LockGroup do
  @moduledoc """
  Takes the group's row lock before a membership ends, the lock
  `RequireActiveGroup` takes for removal, role changes, RSVPs and huddl
  edits, and at the same place: ahead of the membership row and the huddlz.

  Leaving is allowed in an archived group, so the group is locked and nothing
  is asked of it. Holding the lock is what settles a leave against the
  person's own RSVP sent at the same moment: whichever comes second waits,
  then sees what the first one committed.
  """

  use Ash.Resource.Change

  alias Huddlz.Communities.Changes.RequireActiveGroup

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(
      changeset,
      fn changeset ->
        RequireActiveGroup.lock(changeset.data.group_id)
        changeset
      end,
      prepend?: true
    )
  end
end
