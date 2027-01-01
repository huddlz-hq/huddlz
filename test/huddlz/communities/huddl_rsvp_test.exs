defmodule Huddlz.Communities.HuddlRsvpTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Communities
  alias Huddlz.Communities.Group
  alias Huddlz.Communities.GroupMember
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.HuddlAttendee

  require Ash.Query

  describe "creator attendance" do
    test "creating a huddl confirms the creator's attendance and allows cancellation" do
      owner = generate(user(role: :user))
      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))

      huddl =
        generate(
          huddl(
            group_id: group.id,
            creator_id: owner.id,
            actor: owner,
            max_attendees: 1
          )
        )

      assert rsvp_count(huddl) == 1

      assert [%{user_id: user_id}] =
               HuddlAttendee
               |> Ash.Query.for_read(:by_huddl, %{huddl_id: huddl.id})
               |> Ash.read!(authorize?: false)

      assert user_id == owner.id

      huddl
      |> Ash.Changeset.for_update(:cancel_rsvp, %{}, actor: owner)
      |> Ash.update!()

      assert rsvp_count(huddl) == 0
      assert Ash.reload!(huddl).creator_id == owner.id
    end
  end

  describe "RSVP functionality" do
    setup do
      owner = generate(user(role: :user))
      member = generate(user(role: :user))
      non_member = generate(user(role: :user))

      # Create group
      group =
        Group
        |> Ash.Changeset.for_create(
          :create_group,
          %{
            name: "RSVP Test Group",
            description: "A test group",
            location: "Saint Augustine, FL",
            time_zone: "America/New_York",
            is_public: true
          },
          actor: owner
        )
        |> Ash.create!()

      # Add member to group
      GroupMember
      |> Ash.Changeset.for_create(
        :add_member,
        %{
          group_id: group.id,
          user_id: member.id,
          role: "member"
        },
        actor: owner
      )
      |> Ash.create!()

      # Create a huddl
      huddl =
        Huddl
        |> Ash.Changeset.for_create(
          :create,
          %{
            title: "Test Huddl",
            description: "A test huddl",
            starts_at: DateTime.add(DateTime.utc_now(), 1, :day),
            ends_at: DateTime.add(DateTime.utc_now(), 2, :day),
            event_type: :virtual,
            virtual_link: "https://zoom.us/j/123456",
            is_private: false,
            group_id: group.id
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
        non_member: non_member,
        group: group,
        huddl: huddl
      }
    end

    test "member can RSVP to a huddl", %{member: member, huddl: huddl} do
      # RSVP to the huddl
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      assert rsvp_count(huddl) == 1

      # Check that attendee record was created
      attendees =
        HuddlAttendee
        |> Ash.Query.for_read(:by_huddl, %{huddl_id: huddl.id})
        |> Ash.read!(authorize?: false)

      assert length(attendees) == 1
      assert hd(attendees).user_id == member.id
    end

    test "non-member can RSVP to public huddl", %{non_member: non_member, huddl: huddl} do
      # RSVP to the huddl
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: non_member)
      |> Ash.update!()

      assert rsvp_count(huddl) == 1
    end

    test "user cannot RSVP twice to the same huddl", %{member: member, huddl: huddl} do
      # First RSVP
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      # Second RSVP should not increase count
      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      assert rsvp_count(huddl) == 1

      # Still only one attendee record
      attendees =
        HuddlAttendee
        |> Ash.Query.for_read(:by_huddl, %{huddl_id: huddl.id})
        |> Ash.read!(authorize?: false)

      assert length(attendees) == 1
    end

    test "multiple users can RSVP to the same huddl", %{
      member: member,
      owner: owner,
      huddl: huddl
    } do
      # Member RSVPs
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      # Owner RSVPs
      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: owner)
      |> Ash.update!()

      assert rsvp_count(huddl) == 2

      # Check attendees
      attendees =
        HuddlAttendee
        |> Ash.Query.for_read(:by_huddl, %{huddl_id: huddl.id})
        |> Ash.read!(authorize?: false)

      assert length(attendees) == 2
      assert Enum.any?(attendees, &(&1.user_id == member.id))
      assert Enum.any?(attendees, &(&1.user_id == owner.id))
    end

    test "limited huddl allows RSVPs until capacity is reached", %{
      member: member,
      owner: owner,
      huddl: huddl
    } do
      limited_huddl =
        huddl
        |> Ash.Changeset.for_update(:update, %{max_attendees: 2}, actor: owner)
        |> Ash.update!()

      limited_huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      limited_huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: owner)
      |> Ash.update!()

      assert rsvp_count(limited_huddl) == 2
    end

    test "full huddl rejects new RSVPs", %{
      member: member,
      owner: owner,
      non_member: non_member,
      huddl: huddl
    } do
      limited_huddl =
        huddl
        |> Ash.Changeset.for_update(:update, %{max_attendees: 1}, actor: owner)
        |> Ash.update!()

      limited_huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      assert_raise Ash.Error.Invalid, ~r/This huddl is full/, fn ->
        limited_huddl
        |> Ash.reload!()
        |> Ash.Changeset.for_update(:rsvp, %{}, actor: non_member)
        |> Ash.update!()
      end

      assert rsvp_count(limited_huddl) == 1
    end

    test "unlimited huddl (max_attendees nil) accepts every RSVP", %{
      member: member,
      owner: owner,
      non_member: non_member,
      huddl: huddl
    } do
      for actor <- [member, owner, non_member] do
        huddl
        |> Ash.reload!()
        |> Ash.Changeset.for_update(:rsvp, %{}, actor: actor)
        |> Ash.update!()
      end

      assert rsvp_count(huddl) == 3
    end

    test "max_attendees can be set on :create and is enforced", %{
      owner: owner,
      member: member,
      group: group
    } do
      limited_huddl =
        Huddl
        |> Ash.Changeset.for_create(
          :create,
          %{
            title: "Capped Huddl",
            description: "Tiny",
            starts_at: DateTime.add(DateTime.utc_now(), 1, :day),
            ends_at: DateTime.add(DateTime.utc_now(), 2, :day),
            event_type: :virtual,
            virtual_link: "https://zoom.us/j/999",
            is_private: false,
            group_id: group.id,
            max_attendees: 1
          },
          actor: owner
        )
        |> Ash.create!()

      assert_raise Ash.Error.Invalid, ~r/This huddl is full/, fn ->
        limited_huddl
        |> Ash.reload!()
        |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
        |> Ash.update!()
      end

      assert rsvp_count(limited_huddl) == 1
    end

    test "organizer cannot reduce capacity below current RSVPs", %{
      member: member,
      owner: owner,
      non_member: non_member,
      huddl: huddl
    } do
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: non_member)
      |> Ash.update!()

      assert_raise Ash.Error.Invalid,
                   ~r/cannot be less than the current RSVP count/,
                   fn ->
                     Huddlz.Communities.get_huddl!(huddl.id, actor: owner)
                     |> Huddlz.Communities.update_huddl!(%{max_attendees: 1}, actor: owner)
                   end
    end

    test "organizer can clear max_attendees even with existing RSVPs", %{
      member: member,
      owner: owner,
      non_member: non_member,
      huddl: huddl
    } do
      capped =
        huddl
        |> Ash.Changeset.for_update(:update, %{max_attendees: 5}, actor: owner)
        |> Ash.update!()

      for actor <- [member, non_member] do
        capped
        |> Ash.reload!()
        |> Ash.Changeset.for_update(:rsvp, %{}, actor: actor)
        |> Ash.update!()
      end

      uncapped =
        Huddlz.Communities.get_huddl!(capped.id, actor: owner)
        |> Huddlz.Communities.update_huddl!(%{max_attendees: nil}, actor: owner)

      assert uncapped.max_attendees == nil
      assert rsvp_count(uncapped) == 2
    end

    test "user cannot RSVP without an actor", %{huddl: huddl} do
      assert_raise Ash.Error.Invalid, fn ->
        huddl
        |> Ash.Changeset.for_update(:rsvp, %{}, actor: nil)
        |> Ash.update!()
      end
    end

    test "virtual link is only visible after RSVP", %{member: member, huddl: huddl} do
      # Before RSVP, virtual link should not be visible
      huddl_before =
        Huddl
        |> Ash.Query.filter(id: huddl.id)
        |> Ash.Query.load(:visible_virtual_link)
        |> Ash.read_one!(actor: member)

      assert huddl_before.visible_virtual_link == nil

      # After RSVP, virtual link should be visible
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      huddl_after =
        Huddl
        |> Ash.Query.filter(id: huddl.id)
        |> Ash.Query.load(:visible_virtual_link)
        |> Ash.read_one!(actor: member)

      assert huddl_after.visible_virtual_link == "https://zoom.us/j/123456"
    end

    test "user can check their RSVP status", %{member: member, huddl: huddl} do
      # Before RSVP
      result =
        HuddlAttendee
        |> Ash.Query.for_read(:check_rsvp, %{huddl_id: huddl.id}, actor: member)
        |> Ash.read_one(actor: member)

      assert {:ok, nil} = result

      # After RSVP
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      result =
        HuddlAttendee
        |> Ash.Query.for_read(:check_rsvp, %{huddl_id: huddl.id}, actor: member)
        |> Ash.read_one(actor: member)

      assert {:ok, %HuddlAttendee{}} = result
    end

    test "user can see their RSVPs", %{member: member, huddl: huddl} do
      # RSVP to the huddl
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      # Get user's RSVPs
      rsvps =
        HuddlAttendee
        |> Ash.Query.for_read(:by_user, %{}, actor: member)
        |> Ash.read!(actor: member)

      assert length(rsvps) == 1
      assert hd(rsvps).huddl_id == huddl.id
    end

    test "cannot RSVP to private huddl in private group without membership" do
      owner = generate(user(role: :user))
      non_member = generate(user(role: :user))

      # Create private group
      private_group =
        Group
        |> Ash.Changeset.for_create(
          :create_group,
          %{
            name: "RSVP Private Group",
            description: "A private group",
            location: "Saint Augustine, FL",
            time_zone: "America/New_York",
            is_public: false
          },
          actor: owner
        )
        |> Ash.create!()

      # Create private huddl
      private_huddl =
        Huddl
        |> Ash.Changeset.for_create(
          :create,
          %{
            title: "Private Huddl",
            description: "A private huddl",
            starts_at: DateTime.add(DateTime.utc_now(), 1, :day),
            ends_at: DateTime.add(DateTime.utc_now(), 2, :day),
            event_type: :in_person,
            group_location_id: address_book_location_id(private_group.id),
            is_private: true,
            group_id: private_group.id
          },
          actor: owner
        )
        |> Ash.create!()

      # Non-member cannot even read the private huddl
      result =
        Huddl
        |> Ash.Query.filter(id: private_huddl.id)
        |> Ash.read_one(actor: non_member)

      assert {:ok, nil} = result
    end
  end

  describe "members-only huddl mutations" do
    setup do
      owner = generate(user(role: :user))
      member = generate(user(role: :user))
      non_member = generate(user(role: :user))

      {group, _members} =
        generate_group_with_members(
          owner: owner,
          members: [%{user: member, role: :member}]
        )

      huddl =
        generate(
          huddl(
            group_id: group.id,
            creator_id: owner.id,
            actor: owner,
            is_private: true,
            max_attendees: nil
          )
        )

      %{owner: owner, member: member, non_member: non_member, huddl: huddl}
    end

    test "member can RSVP with unlimited capacity and cancel", %{
      member: member,
      huddl: huddl
    } do
      huddl
      |> Communities.rsvp_huddl!(actor: member)

      assert rsvp_count(huddl, member) == 2

      huddl
      |> Ash.reload!(actor: member)
      |> Communities.cancel_rsvp_huddl!(actor: member)

      assert rsvp_count(huddl, member) == 1
    end

    test "member can RSVP with finite capacity", %{
      owner: owner,
      member: member,
      huddl: huddl
    } do
      capped =
        huddl
        |> Communities.update_huddl!(%{max_attendees: 2}, actor: owner)

      capped
      |> Communities.rsvp_huddl!(actor: member)

      assert rsvp_count(capped, member) == 2
    end

    test "organizer capacity changes use the current members-only RSVP count", %{
      owner: owner,
      member: member,
      huddl: huddl
    } do
      huddl
      |> Communities.rsvp_huddl!(actor: member)

      assert_raise Ash.Error.Invalid,
                   ~r/cannot be less than the current RSVP count/,
                   fn ->
                     huddl
                     |> Ash.reload!(actor: owner)
                     |> Communities.update_huddl!(%{max_attendees: 1}, actor: owner)
                   end

      updated =
        huddl
        |> Ash.reload!(actor: owner)
        |> Communities.update_huddl!(%{max_attendees: 3}, actor: owner)

      assert updated.max_attendees == 3
    end

    test "non-member cannot RSVP", %{owner: owner, non_member: non_member, huddl: huddl} do
      assert_raise Ash.Error.Forbidden, fn ->
        huddl
        |> Communities.rsvp_huddl!(actor: non_member)
      end

      assert rsvp_count(huddl, owner) == 1
    end

    test "a missing locked huddl returns an Ash error", %{
      member: member,
      huddl: huddl
    } do
      # Simulate a stale record independently of the draft-only deletion policy.
      Communities.destroy_huddl!(huddl, authorize?: false)

      assert {:error, error} =
               huddl
               |> Communities.rsvp_huddl(actor: member, authorize?: false)

      assert Exception.message(error) =~ "This huddl is no longer available"
    end
  end

  describe "RSVP cancellation functionality" do
    setup do
      owner = generate(user(role: :user))
      member = generate(user(role: :user))
      other_user = generate(user(role: :user))

      # Create group
      group =
        Group
        |> Ash.Changeset.for_create(
          :create_group,
          %{
            name: "RSVP Test Group",
            description: "A test group",
            location: "Saint Augustine, FL",
            time_zone: "America/New_York",
            is_public: true
          },
          actor: owner
        )
        |> Ash.create!()

      # Add member to group
      GroupMember
      |> Ash.Changeset.for_create(
        :add_member,
        %{
          group_id: group.id,
          user_id: member.id,
          role: "member"
        },
        actor: owner
      )
      |> Ash.create!()

      # Create a huddl
      huddl =
        Huddl
        |> Ash.Changeset.for_create(
          :create,
          %{
            title: "Test Huddl",
            description: "A test huddl",
            starts_at: DateTime.add(DateTime.utc_now(), 1, :day),
            ends_at: DateTime.add(DateTime.utc_now(), 2, :day),
            event_type: :virtual,
            virtual_link: "https://zoom.us/j/123456",
            is_private: false,
            group_id: group.id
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
        other_user: other_user,
        group: group,
        huddl: huddl
      }
    end

    test "user can cancel their own RSVP", %{member: member, huddl: huddl} do
      # First RSVP to the huddl
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      # Verify RSVP exists
      assert rsvp_count(huddl) == 1

      # Cancel the RSVP
      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:cancel_rsvp, %{}, actor: member)
      |> Ash.update!()

      assert rsvp_count(huddl) == 0

      # Verify attendee record was deleted
      attendees =
        HuddlAttendee
        |> Ash.Query.for_read(:by_huddl, %{huddl_id: huddl.id})
        |> Ash.read!(authorize?: false)

      assert Enum.empty?(attendees)
    end

    test "cancelling an RSVP leaves what the caller loaded alone", %{member: member, huddl: huddl} do
      huddl = Ash.load!(huddl, [group: [:member_count]], actor: member)
      Communities.rsvp_huddl!(huddl, actor: member)

      cancelled = Communities.cancel_rsvp_huddl!(huddl, actor: member)

      assert cancelled.group.member_count == huddl.group.member_count
    end

    test "cancelling RSVP when not RSVPed returns unchanged", %{member: member, huddl: huddl} do
      # Try to cancel without having RSVPed
      huddl
      |> Ash.Changeset.for_update(:cancel_rsvp, %{}, actor: member)
      |> Ash.update!()

      assert rsvp_count(huddl) == 0
    end

    test "user cannot cancel someone else's RSVP", %{
      member: member,
      other_user: other_user,
      huddl: huddl
    } do
      # Member RSVPs
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      # Other user trying to cancel — with the actor-based reshape, calling
      # cancel_rsvp without a matching attendee record is a no-op (idempotent),
      # but other_user has no record so nothing changes.
      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:cancel_rsvp, %{}, actor: other_user)
      |> Ash.update!()

      attendees =
        Huddlz.Communities.HuddlAttendee
        |> Ash.Query.for_read(:by_huddl, %{huddl_id: huddl.id})
        |> Ash.read!(authorize?: false)

      assert Enum.any?(attendees, &(&1.user_id == member.id))
    end

    test "multiple users can cancel their RSVPs independently", %{
      member: member,
      owner: owner,
      huddl: huddl
    } do
      # Both users RSVP
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: owner)
      |> Ash.update!()

      assert rsvp_count(huddl) == 2

      # Member cancels their RSVP
      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:cancel_rsvp, %{}, actor: member)
      |> Ash.update!()

      assert rsvp_count(huddl) == 1

      # Owner cancels their RSVP
      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:cancel_rsvp, %{}, actor: owner)
      |> Ash.update!()

      assert rsvp_count(huddl) == 0
    end

    test "user can RSVP again after cancelling", %{member: member, huddl: huddl} do
      # RSVP
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      # Cancel
      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:cancel_rsvp, %{}, actor: member)
      |> Ash.update!()

      # RSVP again
      huddl
      |> Ash.reload!()
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: member)
      |> Ash.update!()

      assert rsvp_count(huddl) == 1

      # Verify attendee record exists
      attendees =
        HuddlAttendee
        |> Ash.Query.for_read(:by_huddl, %{huddl_id: huddl.id})
        |> Ash.read!(authorize?: false)

      assert length(attendees) == 1
      assert hd(attendees).user_id == member.id
    end
  end

  describe "attendee list authorization" do
    setup do
      owner = generate(user(role: :user))
      organizer = generate(user(role: :user))
      member = generate(user(role: :user))
      attendee = generate(user(role: :user))
      non_attendee = generate(user(role: :user))

      # Create group
      group =
        Group
        |> Ash.Changeset.for_create(
          :create_group,
          %{
            name: "RSVP Test Group",
            description: "A test group",
            location: "Saint Augustine, FL",
            time_zone: "America/New_York",
            is_public: true
          },
          actor: owner
        )
        |> Ash.create!()

      # Add organizer to group
      GroupMember
      |> Ash.Changeset.for_create(
        :add_member,
        %{
          group_id: group.id,
          user_id: organizer.id,
          role: "organizer"
        },
        actor: owner
      )
      |> Ash.create!()

      # Add member to group
      GroupMember
      |> Ash.Changeset.for_create(
        :add_member,
        %{
          group_id: group.id,
          user_id: member.id,
          role: "member"
        },
        actor: owner
      )
      |> Ash.create!()

      # Schedule a huddl
      huddl =
        Huddl
        |> Ash.Changeset.for_create(
          :create,
          %{
            title: "Test Huddl",
            description: "A test huddl",
            starts_at: DateTime.add(DateTime.utc_now(), 1, :day),
            ends_at: DateTime.add(DateTime.utc_now(), 2, :day),
            event_type: :virtual,
            virtual_link: "https://zoom.us/j/123456",
            is_private: false,
            group_id: group.id
          },
          actor: owner
        )
        |> Ash.create!()

      # Have attendee RSVP to the huddl
      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: attendee)
      |> Ash.update!()

      %{
        owner: owner,
        organizer: organizer,
        member: member,
        attendee: attendee,
        non_attendee: non_attendee,
        group: group,
        huddl: huddl
      }
    end

    test "attendee can see attendee list", %{attendee: attendee, huddl: huddl} do
      # Attendee can see who's attending
      result =
        HuddlAttendee
        |> Ash.Query.for_read(:by_huddl, %{huddl_id: huddl.id})
        |> Ash.read(actor: attendee)

      assert {:ok, attendees} = result
      assert length(attendees) == 2
      assert Enum.any?(attendees, &(&1.user_id == attendee.id))
    end

    test "group owner who is not going cannot see attendee list", %{owner: owner, huddl: huddl} do
      # Creating the huddl RSVPd the owner; step out of it first.
      huddl |> Ash.Changeset.for_update(:cancel_rsvp, %{}, actor: owner) |> Ash.update!()

      result =
        HuddlAttendee
        |> Ash.Query.for_read(:by_huddl, %{huddl_id: huddl.id})
        |> Ash.read(actor: owner)

      assert {:ok, []} = result
    end

    test "group organizer who is not going cannot see attendee list", %{
      organizer: organizer,
      huddl: huddl
    } do
      result =
        HuddlAttendee
        |> Ash.Query.for_read(:by_huddl, %{huddl_id: huddl.id})
        |> Ash.read(actor: organizer)

      assert {:ok, []} = result
    end

    test "group member who is not attending cannot see attendee list", %{
      member: member,
      huddl: huddl
    } do
      # Group member who hasn't RSVPed cannot see attendee list
      result =
        HuddlAttendee
        |> Ash.Query.for_read(:by_huddl, %{huddl_id: huddl.id})
        |> Ash.read(actor: member)

      assert {:ok, []} = result
    end

    test "non-attendee cannot see attendee list", %{non_attendee: non_attendee, huddl: huddl} do
      # Non-attendee cannot see attendee list
      result =
        HuddlAttendee
        |> Ash.Query.for_read(:by_huddl, %{huddl_id: huddl.id})
        |> Ash.read(actor: non_attendee)

      assert {:ok, []} = result
    end

    test "anonymous user cannot see attendee list", %{huddl: huddl} do
      # Anonymous user cannot see attendee list
      result =
        HuddlAttendee
        |> Ash.Query.for_read(:by_huddl, %{huddl_id: huddl.id})
        |> Ash.read(actor: nil)

      assert {:ok, []} = result
    end

    test "admin needs ordinary participation to see the attendee list", %{
      huddl: huddl,
      attendee: attendee
    } do
      admin = generate(user(role: :admin))

      # An administrator without participation has the same visibility as any nonattendee.
      result =
        HuddlAttendee
        |> Ash.Query.for_read(:by_huddl, %{huddl_id: huddl.id})
        |> Ash.read(actor: admin)

      assert {:ok, []} = result
      Huddlz.Communities.rsvp_huddl!(huddl, actor: admin)

      attendees =
        HuddlAttendee
        |> Ash.Query.for_read(:by_huddl, %{huddl_id: huddl.id}, actor: admin)
        |> Ash.read!()

      assert Enum.any?(attendees, &(&1.user_id == attendee.id))
    end
  end

  # Helper to load the rsvp_count aggregate from the database
  defp rsvp_count(huddl) do
    huddl |> Ash.reload!() |> Ash.load!(:rsvp_count, authorize?: false) |> Map.get(:rsvp_count)
  end

  defp rsvp_count(huddl, actor) do
    huddl
    |> Ash.reload!(actor: actor)
    |> Ash.load!(:rsvp_count, actor: actor)
    |> Map.get(:rsvp_count)
  end
end
