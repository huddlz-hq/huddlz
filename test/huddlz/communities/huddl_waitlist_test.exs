defmodule Huddlz.Communities.HuddlWaitlistTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Communities
  alias Huddlz.Communities.Group
  alias Huddlz.Communities.GroupMember
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.HuddlAttendee
  alias Huddlz.Notifications

  describe "archived waitlist history" do
    setup :setup_group_and_capped_huddl

    @tag :archived_waitlist
    test "owners and organizers retain access while ordinary members remain excluded", %{
      owner: owner,
      member: member,
      waitlister: waitlister,
      group: group,
      huddl: huddl
    } do
      organizer = generate(user(role: :user))

      generate(
        group_member(group_id: group.id, user_id: organizer.id, role: :organizer, actor: owner)
      )

      Communities.rsvp_huddl!(huddl, actor: member)
      Communities.join_waitlist_huddl!(huddl, actor: waitlister)

      for manager <- [owner, organizer] do
        assert [%{user_id: user_id}] = Communities.list_huddl_waitlist!(huddl.id, actor: manager)
        assert user_id == waitlister.id
      end

      Communities.cancel_huddl!(huddl, nil, actor: owner)
      Communities.archive_group!(group, actor: owner)

      for manager <- [owner, organizer] do
        assert [%{user_id: user_id}] = Communities.list_huddl_waitlist!(huddl.id, actor: manager)
        assert user_id == waitlister.id
      end

      assert [] == Communities.list_huddl_waitlist!(huddl.id, actor: member)
      assert [] == Communities.list_huddl_waitlist!(huddl.id, actor: waitlister)
    end
  end

  describe "leaving the waitlist" do
    setup :setup_group_and_capped_huddl

    test "takes someone off the waitlist", %{member: member, waitlister: waitlister, huddl: huddl} do
      Communities.rsvp_huddl!(huddl, actor: member)
      Communities.join_waitlist_huddl!(huddl, actor: waitlister)

      Communities.leave_waitlist_huddl!(huddl, actor: waitlister)

      assert %{attendance_state: "none"} =
               Communities.get_huddl!(huddl.id, actor: waitlister, load: [:attendance_state])
    end

    test "keeps a spot that opened for them while they decided", %{
      member: member,
      waitlister: waitlister,
      huddl: huddl
    } do
      Communities.rsvp_huddl!(huddl, actor: member)
      Communities.join_waitlist_huddl!(huddl, actor: waitlister)
      Communities.cancel_rsvp_huddl!(huddl, actor: member)

      Communities.leave_waitlist_huddl!(huddl, actor: waitlister)

      assert %{attendance_state: "confirmed"} =
               Communities.get_huddl!(huddl.id, actor: waitlister, load: [:attendance_state])
    end
  end

  describe "joining the waitlist" do
    setup :setup_group_and_capped_huddl

    test "capacity and queue length are the same even when a viewer can only read their own spot",
         %{owner: owner, member: member, waitlister: waitlister, group: group, huddl: huddl} do
      drop_in = generate(user())
      Communities.rsvp_huddl!(huddl, actor: member)
      Communities.join_waitlist_huddl!(huddl, actor: waitlister)
      Communities.join_waitlist_huddl!(huddl, actor: drop_in)
      Communities.cancel_huddl!(huddl, nil, actor: owner)

      group
      |> Ash.Changeset.for_update(:update_details, %{is_public: false}, actor: owner)
      |> Ash.update!()

      assert [%{user_id: id}] = Ash.read!(HuddlAttendee, actor: drop_in)
      assert id == drop_in.id

      for viewer <- [owner, drop_in] do
        assert %{rsvp_count: 1, waitlist_count: 2, at_capacity: true} =
                 Communities.get_huddl!(huddl.id,
                   actor: viewer,
                   load: [:rsvp_count, :waitlist_count, :at_capacity]
                 )
      end
    end

    test "user can join the waitlist when the huddl is full", %{
      huddl: huddl,
      member: member,
      waitlister: waitlister
    } do
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:join_waitlist, %{}, actor: waitlister)
      |> Ash.update!()

      assert rsvp_count(huddl) == 1
      assert waitlist_count(huddl) == 1

      [entry] =
        HuddlAttendee
        |> Ash.Query.for_read(:waitlist_for_huddl, %{huddl_id: huddl.id})
        |> Ash.read!(authorize?: false)

      assert entry.user_id == waitlister.id
      assert %DateTime{} = entry.waitlisted_at
    end

    test "join_waitlist rejects when the huddl is not yet full", %{
      huddl: huddl,
      waitlister: waitlister
    } do
      assert_raise Ash.Error.Invalid, ~r/still has open spots/, fn ->
        huddl
        |> Ash.Changeset.for_update(:join_waitlist, %{}, actor: waitlister)
        |> Ash.update!()
      end
    end

    test "join_waitlist rejects when no capacity is set", %{
      group: group,
      owner: owner,
      waitlister: waitlister
    } do
      uncapped =
        Huddl
        |> Ash.Changeset.for_create(
          :create,
          %{
            title: "Open Huddl",
            description: "No cap",
            starts_at: DateTime.add(DateTime.utc_now(), 1, :day),
            ends_at: DateTime.add(DateTime.utc_now(), 2, :day),
            event_type: :virtual,
            virtual_link: "https://zoom.us/j/000",
            is_private: false,
            group_id: group.id
          },
          actor: owner
        )
        |> Ash.create!()

      assert_raise Ash.Error.Invalid, ~r/no capacity limit/, fn ->
        uncapped
        |> Ash.Changeset.for_update(:join_waitlist, %{}, actor: waitlister)
        |> Ash.update!()
      end
    end

    test "joining the waitlist twice is a no-op", %{
      huddl: huddl,
      member: member,
      waitlister: waitlister
    } do
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      huddl = Ash.reload!(huddl)

      huddl
      |> Ash.Changeset.for_update(:join_waitlist, %{}, actor: waitlister)
      |> Ash.update!()

      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:join_waitlist, %{}, actor: waitlister)
      |> Ash.update!()

      assert waitlist_count(huddl) == 1
    end

    test "rsvp_count excludes waitlist entries", %{
      huddl: huddl,
      member: member,
      waitlister: waitlister
    } do
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:join_waitlist, %{}, actor: waitlister)
      |> Ash.update!()

      assert rsvp_count(huddl) == 1
      assert waitlist_count(huddl) == 1
    end
  end

  describe "leaving the waitlist via cancel_rsvp" do
    setup :setup_group_and_capped_huddl

    test "user can leave the waitlist", %{
      huddl: huddl,
      member: member,
      waitlister: waitlister
    } do
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:join_waitlist, %{}, actor: waitlister)
      |> Ash.update!()

      assert waitlist_count(huddl) == 1

      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:cancel_rsvp, %{}, actor: waitlister)
      |> Ash.update!()

      assert waitlist_count(huddl) == 0
      assert rsvp_count(huddl) == 1
    end

    test "leaving the waitlist does not promote others", %{
      huddl: huddl,
      member: member,
      waitlister: waitlister,
      second_waitlister: second_waitlister
    } do
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      Enum.each([waitlister, second_waitlister], fn user ->
        huddl
        |> Ash.reload!()
        |> Ash.Changeset.for_update(:join_waitlist, %{}, actor: user)
        |> Ash.update!()
      end)

      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:cancel_rsvp, %{}, actor: waitlister)
      |> Ash.update!()

      # Second waitlister stays on waitlist; only an attendee cancellation
      # frees a real seat.
      assert rsvp_count(huddl) == 1
      assert waitlist_count(huddl) == 1
    end
  end

  describe "promotion on attendee cancellation" do
    setup :setup_group_and_capped_huddl

    test "oldest waitlist entry is promoted when an attendee cancels", %{
      huddl: huddl,
      member: member,
      waitlister: waitlister,
      second_waitlister: second_waitlister
    } do
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:join_waitlist, %{}, actor: waitlister)
      |> Ash.update!()

      # Force the second waitlister's timestamp to be later
      Process.sleep(5)

      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:join_waitlist, %{}, actor: second_waitlister)
      |> Ash.update!()

      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:cancel_rsvp, %{}, actor: member)
      |> Ash.update!()

      assert rsvp_count(huddl) == 1
      assert waitlist_count(huddl) == 1

      attendees =
        HuddlAttendee
        |> Ash.Query.for_read(:by_huddl, %{huddl_id: huddl.id})
        |> Ash.read!(authorize?: false)

      assert [%{user_id: promoted_id}] = attendees
      assert promoted_id == waitlister.id
    end

    test "no promotion when there is no waitlist", %{huddl: huddl, member: member} do
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:cancel_rsvp, %{}, actor: member)
      |> Ash.update!()

      assert rsvp_count(huddl) == 0
      assert waitlist_count(huddl) == 0
    end
  end

  describe "promotion on capacity increase" do
    setup :setup_group_and_capped_huddl

    test "raising max_attendees promotes waitlisted users in order", %{
      huddl: huddl,
      owner: owner,
      member: member,
      waitlister: waitlister,
      second_waitlister: second_waitlister
    } do
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:join_waitlist, %{}, actor: waitlister)
      |> Ash.update!()

      Process.sleep(5)

      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:join_waitlist, %{}, actor: second_waitlister)
      |> Ash.update!()

      assert rsvp_count(huddl) == 1
      assert waitlist_count(huddl) == 2

      Huddlz.Communities.get_huddl!(huddl.id, actor: owner)
      |> Huddlz.Communities.update_huddl!(%{max_attendees: 3}, actor: owner)

      assert rsvp_count(huddl) == 3
      assert waitlist_count(huddl) == 0
      assert [_] = promotion_notices(waitlister)
      assert [_] = promotion_notices(second_waitlister)
    end

    test "lifting cap (nil) promotes everyone on the waitlist", %{
      huddl: huddl,
      owner: owner,
      member: member,
      waitlister: waitlister,
      second_waitlister: second_waitlister
    } do
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      Enum.each([waitlister, second_waitlister], fn user ->
        huddl
        |> Ash.reload!()
        |> Ash.Changeset.for_update(:join_waitlist, %{}, actor: user)
        |> Ash.update!()
      end)

      Huddlz.Communities.get_huddl!(huddl.id, actor: owner)
      |> Huddlz.Communities.update_huddl!(%{max_attendees: nil}, actor: owner)

      assert rsvp_count(huddl) == 3
      assert waitlist_count(huddl) == 0
    end

    test "raising capacity by less than waitlist size promotes only enough to fill", %{
      huddl: huddl,
      owner: owner,
      member: member,
      waitlister: waitlister,
      second_waitlister: second_waitlister
    } do
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:join_waitlist, %{}, actor: waitlister)
      |> Ash.update!()

      Process.sleep(5)

      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:join_waitlist, %{}, actor: second_waitlister)
      |> Ash.update!()

      Huddlz.Communities.get_huddl!(huddl.id, actor: owner)
      |> Huddlz.Communities.update_huddl!(%{max_attendees: 2}, actor: owner)
      |> Huddlz.Communities.update_huddl!(%{max_attendees: 2}, actor: owner)

      assert rsvp_count(huddl) == 2
      assert waitlist_count(huddl) == 1
      assert [%{payload: payload}] = promotion_notices(waitlister)
      assert payload["huddl_id"] == huddl.id
      assert [] = promotion_notices(second_waitlister)
      assert [] = promotion_notices(member)
    end
  end

  describe "at_capacity calculation" do
    setup do
      owner = generate(user(role: :user))
      member = generate(user(role: :user))
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
      generate(group_member(group_id: group.id, user_id: member.id, role: :member, actor: owner))
      %{owner: owner, member: member, group: group}
    end

    test "is false when rsvp_count is below max_attendees", %{owner: owner, group: group} do
      huddl = capped_huddl(owner, group, 2)
      assert load_at_capacity(huddl) == false
    end

    test "is true once rsvp_count reaches max_attendees", %{
      owner: owner,
      group: group
    } do
      huddl = capped_huddl(owner, group, 1)

      assert load_at_capacity(huddl) == true
    end

    test "is false for an uncapped huddl regardless of rsvp_count", %{
      owner: owner,
      member: member,
      group: group
    } do
      huddl = capped_huddl(owner, group, nil)

      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      assert load_at_capacity(huddl) == false
    end
  end

  defp promotion_notices(person) do
    Notifications.list_for_user!(actor: person, page: false)
    |> Enum.filter(&(&1.trigger == "waitlist_promoted"))
  end

  defp capped_huddl(owner, group, max_attendees) do
    Huddl
    |> Ash.Changeset.for_create(
      :create,
      %{
        title: "Capacity Calc Huddl",
        description: "x",
        starts_at: DateTime.add(DateTime.utc_now(), 1, :day),
        ends_at: DateTime.add(DateTime.utc_now(), 2, :day),
        event_type: :virtual,
        virtual_link: "https://zoom.us/j/cap",
        is_private: false,
        group_id: group.id,
        max_attendees: max_attendees
      },
      actor: owner
    )
    |> Ash.create!()
  end

  defp load_at_capacity(huddl) do
    huddl |> Ash.reload!() |> Ash.load!(:at_capacity, authorize?: false) |> Map.get(:at_capacity)
  end

  defp setup_group_and_capped_huddl(_) do
    owner = generate(user(role: :user))
    member = generate(user(role: :user))
    waitlister = generate(user(role: :user))
    second_waitlister = generate(user(role: :user))

    group =
      Group
      |> Ash.Changeset.for_create(
        :create_group,
        %{
          name: "Waitlist Test Group",
          description: "A test group",
          location: "Saint Augustine, FL",
          time_zone: "America/New_York",
          is_public: true
        },
        actor: owner
      )
      |> Ash.create!()

    Enum.each([member, waitlister, second_waitlister], fn user ->
      GroupMember
      |> Ash.Changeset.for_create(
        :add_member,
        %{group_id: group.id, user_id: user.id, role: "member"},
        actor: owner
      )
      |> Ash.create!()
    end)

    huddl =
      Huddl
      |> Ash.Changeset.for_create(
        :create,
        %{
          title: "Capped Huddl",
          description: "A small huddl",
          starts_at: DateTime.add(DateTime.utc_now(), 1, :day),
          ends_at: DateTime.add(DateTime.utc_now(), 2, :day),
          event_type: :virtual,
          virtual_link: "https://zoom.us/j/123456",
          is_private: false,
          group_id: group.id,
          max_attendees: 1
        },
        actor: owner
      )
      |> Ash.create!()

    huddl
    |> Ash.Changeset.for_update(:cancel_rsvp, %{}, actor: owner)
    |> Ash.update!()

    %{
      owner: owner,
      member: member,
      waitlister: waitlister,
      second_waitlister: second_waitlister,
      group: group,
      huddl: huddl
    }
  end

  defp rsvp_count(huddl) do
    huddl |> Ash.reload!() |> Ash.load!(:rsvp_count, authorize?: false) |> Map.get(:rsvp_count)
  end

  defp waitlist_count(huddl) do
    huddl
    |> Ash.reload!()
    |> Ash.load!(:waitlist_count, authorize?: false)
    |> Map.get(:waitlist_count)
  end
end
