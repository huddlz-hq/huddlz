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

  describe "release_members_only_in_group/3" do
    test "releases a spot on a draft only members will be able to go to", context do
      draft = generate(huddl(group_id: context.group.id, actor: context.owner, draft: true))
      assert [_spot] = spots(draft, context.owner)

      ReleaseSpots.release_members_only_in_group(context.owner, context.group.id, [])

      assert spots(draft, context.owner) == []
    end
  end

  describe "deleting the account that owns a private group" do
    test "promotes nobody into a huddl the deletion cancels", context do
      owner = generate(user(hashed_password: Bcrypt.hash_pwd_salt("Password123!")))
      group = generate(group(owner_id: owner.id, is_public: false, actor: owner))

      generate(
        group_member(group_id: group.id, user_id: context.member.id, role: "member", actor: owner)
      )

      huddl = generate(huddl(group_id: group.id, actor: owner, max_attendees: 1))
      Communities.join_waitlist_huddl!(huddl, actor: context.member)

      Huddlz.Accounts.delete_account!(owner, "Password123!", actor: owner)

      notices =
        Huddlz.Notifications.list_for_user!(actor: context.member, page: false)
        |> Enum.map(& &1.trigger)

      refute "waitlist_promoted" in notices
      assert "huddl_cancelled" in notices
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
