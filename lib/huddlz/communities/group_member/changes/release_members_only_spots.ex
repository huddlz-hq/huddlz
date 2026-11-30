defmodule Huddlz.Communities.GroupMember.Changes.ReleaseMembersOnlySpots do
  @moduledoc """
  Once a membership is gone the person can no longer go to, or see, the
  group's members-only huddlz, so their upcoming RSVP and waitlist spots on
  those huddlz are released and the waitlist moves up. Spots on huddlz that are
  open to everyone stay: an RSVP there never needed the membership.

  The person is not told separately. Being removed has its own notice, and
  someone who leaves chose to.
  """

  use Ash.Resource.Change

  alias Huddlz.Accounts.User
  alias Huddlz.Communities.ReleaseSpots

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn changeset, membership ->
      user = Ash.get!(User, membership.user_id, authorize?: false)

      ReleaseSpots.release_members_only_in_group(
        user,
        membership.group_id,
        Huddlz.Audit.nested_opts(changeset)
      )

      {:ok, membership}
    end)
  end
end
