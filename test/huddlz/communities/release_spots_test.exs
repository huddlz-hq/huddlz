defmodule Huddlz.Communities.ReleaseSpotsTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Communities
  alias Huddlz.Communities.ReleaseSpots

  setup do
    owner = generate(user(role: :user))
    group = generate(group(owner_id: owner.id, is_public: false, actor: owner))
    member = generate(user(role: :user))

    generate(group_member(group_id: group.id, user_id: member.id, role: "member", actor: owner))

    {:ok, %{owner: owner, group: group, member: member}}
  end

  describe "release_upcoming/2" do
    test "releases a spot on a members-only huddl", context do
      huddl = generate(huddl(group_id: context.group.id, actor: context.owner))
      rsvp!(huddl, context.member)

      ReleaseSpots.release_upcoming(context.member, [])

      assert spots(huddl, context.member) == []
    end

    test "leaves a spot on a cancelled huddl as history", context do
      public_group =
        generate(group(owner_id: context.owner.id, is_public: true, actor: context.owner))

      huddl = generate(huddl(group_id: public_group.id, actor: context.owner))
      rsvp!(huddl, context.member)
      Communities.cancel_huddl!(huddl, "Venue closed", actor: context.owner)

      assert ReleaseSpots.release_upcoming(context.member, []) == []
      assert [_spot] = spots(huddl, context.member)
    end
  end

  defp rsvp!(huddl, user) do
    huddl
    |> Ash.Changeset.for_update(:rsvp, %{}, actor: user)
    |> Ash.update!()
  end

  defp spots(huddl, user),
    do: Communities.check_user_rsvp!(huddl.id, actor: user, authorize?: false)
end
