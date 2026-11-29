defmodule Huddlz.Communities.HuddlAccessControlTest do
  use Huddlz.DataCase, async: true

  import Huddlz.Generator

  alias Huddlz.Communities.Huddl

  describe "create authorization" do
    setup do
      owner = generate(user(role: :user))
      organizer = generate(user(role: :user))
      member = generate(user(role: :user))
      non_member = generate(user(role: :user))
      admin = generate(user(role: :admin))

      {group, _} =
        generate_group_with_members(
          owner: owner,
          group: [is_public: true],
          members: [
            %{user: organizer, role: :organizer},
            %{user: member, role: :member}
          ]
        )

      %{
        owner: owner,
        organizer: organizer,
        member: member,
        non_member: non_member,
        admin: admin,
        group: group
      }
    end

    test "owner can create huddl", %{owner: owner, group: group} do
      assert {:ok, huddl} =
               Huddl
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   title: "Owner's Huddl",
                   description: "Test huddl by owner",
                   starts_at: DateTime.utc_now() |> DateTime.add(1, :day),
                   ends_at: DateTime.utc_now() |> DateTime.add(1, :day) |> DateTime.add(2, :hour),
                   event_type: :in_person,
                   group_location_id: address_book_location_id(group.id),
                   group_id: group.id
                 },
                 actor: owner
               )
               |> Ash.create()

      assert huddl.title == "Owner's Huddl"
      assert huddl.group_id == group.id
      assert huddl.creator_id == owner.id
    end

    test "organizer can create huddl", %{organizer: organizer, group: group} do
      assert {:ok, huddl} =
               Huddl
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   title: "Organizer's Huddl",
                   description: "Test huddl by organizer",
                   starts_at: DateTime.utc_now() |> DateTime.add(1, :day),
                   ends_at: DateTime.utc_now() |> DateTime.add(1, :day) |> DateTime.add(2, :hour),
                   event_type: :virtual,
                   virtual_link: "https://zoom.us/j/123456",
                   group_id: group.id
                 },
                 actor: organizer
               )
               |> Ash.create()

      assert huddl.title == "Organizer's Huddl"
    end

    test "regular member cannot create huddl", %{member: member, group: group} do
      assert {:error, %Ash.Error.Forbidden{}} =
               Huddl
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   title: "Member's Huddl",
                   description: "Test huddl by member",
                   starts_at: DateTime.utc_now() |> DateTime.add(1, :day),
                   ends_at: DateTime.utc_now() |> DateTime.add(1, :day) |> DateTime.add(2, :hour),
                   event_type: :in_person,
                   group_location_id: address_book_location_id(group.id),
                   group_id: group.id
                 },
                 actor: member
               )
               |> Ash.create()
    end

    test "non-member cannot create huddl", %{non_member: non_member, group: group} do
      assert {:error, %Ash.Error.Forbidden{}} =
               Huddl
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   title: "Non-member's Huddl",
                   description: "Test huddl by non-member",
                   starts_at: DateTime.utc_now() |> DateTime.add(1, :day),
                   ends_at: DateTime.utc_now() |> DateTime.add(1, :day) |> DateTime.add(2, :hour),
                   event_type: :in_person,
                   group_location_id: address_book_location_id(group.id),
                   group_id: group.id
                 },
                 actor: non_member
               )
               |> Ash.create()
    end

    test "admin cannot create a huddl in a group they do not organize", %{
      admin: admin,
      group: group
    } do
      assert {:error, %Ash.Error.Forbidden{}} =
               Huddl
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   title: "Admin's Huddl",
                   description: "Test huddl by admin",
                   starts_at: DateTime.utc_now() |> DateTime.add(1, :day),
                   ends_at: DateTime.utc_now() |> DateTime.add(1, :day) |> DateTime.add(2, :hour),
                   event_type: :in_person,
                   group_location_id: address_book_location_id(group.id),
                   group_id: group.id
                 },
                 actor: admin
               )
               |> Ash.create()
    end
  end

  describe "force private for private groups" do
    test "private groups create private huddls even if is_private is false" do
      owner = generate(user(role: :user))
      private_group = generate(group(is_public: false, owner_id: owner.id, actor: owner))

      assert {:ok, huddl} =
               Huddl
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   title: "Should be private",
                   description: "Test huddl",
                   starts_at: DateTime.utc_now() |> DateTime.add(1, :day),
                   ends_at: DateTime.utc_now() |> DateTime.add(1, :day) |> DateTime.add(2, :hour),
                   event_type: :in_person,
                   group_location_id: address_book_location_id(private_group.id),
                   # Explicitly set to false
                   is_private: false,
                   group_id: private_group.id
                 },
                 actor: owner
               )
               |> Ash.create()

      # Should be forced to true
      assert huddl.is_private == true
    end

    test "public groups respect is_private setting" do
      owner = generate(user(role: :user))
      public_group = generate(group(is_public: true, owner_id: owner.id, actor: owner))

      # Test with is_private = false
      assert {:ok, public_huddl} =
               Huddl
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   title: "Public Huddl",
                   description: "Test huddl",
                   starts_at: DateTime.utc_now() |> DateTime.add(1, :day),
                   ends_at: DateTime.utc_now() |> DateTime.add(1, :day) |> DateTime.add(2, :hour),
                   event_type: :in_person,
                   group_location_id: address_book_location_id(public_group.id),
                   is_private: false,
                   group_id: public_group.id
                 },
                 actor: owner
               )
               |> Ash.create()

      assert public_huddl.is_private == false

      # Test with is_private = true
      assert {:ok, private_huddl} =
               Huddl
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   title: "Private Huddl in Public Group",
                   description: "Test huddl",
                   starts_at: DateTime.utc_now() |> DateTime.add(2, :day),
                   ends_at: DateTime.utc_now() |> DateTime.add(2, :day) |> DateTime.add(2, :hour),
                   event_type: :in_person,
                   group_location_id: address_book_location_id(public_group.id),
                   is_private: true,
                   group_id: public_group.id
                 },
                 actor: owner
               )
               |> Ash.create()

      assert private_huddl.is_private == true
    end
  end

  describe "read authorization and visibility" do
    setup do
      owner = generate(user(role: :user))
      member = generate(user(role: :user))
      non_member = generate(user(role: :user))

      public_group = generate(group(is_public: true, owner_id: owner.id, actor: owner))
      private_group = generate(group(is_public: false, owner_id: owner.id, actor: owner))

      # Add member to both groups
      generate(
        group_member(group_id: public_group.id, user_id: member.id, role: :member, actor: owner)
      )

      generate(
        group_member(group_id: private_group.id, user_id: member.id, role: :member, actor: owner)
      )

      # Create huddls
      public_huddl_in_public_group =
        generate(
          huddl(
            is_private: false,
            group_id: public_group.id,
            creator_id: owner.id,
            title: "Public Huddl in Public Group",
            actor: owner
          )
        )

      private_huddl_in_public_group =
        generate(
          huddl(
            is_private: true,
            group_id: public_group.id,
            creator_id: owner.id,
            title: "Private Huddl in Public Group",
            actor: owner
          )
        )

      huddl_in_private_group =
        generate(
          huddl(
            # Will be forced to true
            is_private: true,
            group_id: private_group.id,
            creator_id: owner.id,
            title: "Huddl in Private Group",
            actor: owner
          )
        )

      %{
        owner: owner,
        member: member,
        non_member: non_member,
        public_group: public_group,
        private_group: private_group,
        public_huddl_in_public_group: public_huddl_in_public_group,
        private_huddl_in_public_group: private_huddl_in_public_group,
        huddl_in_private_group: huddl_in_private_group
      }
    end

    test "members can see all huddls in their groups", %{member: member} do
      huddls = Huddl |> Ash.read!(actor: member)
      titles = Enum.map(huddls, & &1.title) |> Enum.sort()

      assert "Huddl in Private Group" in titles
      assert "Private Huddl in Public Group" in titles
      assert "Public Huddl in Public Group" in titles
    end

    test "non-members can only see public huddls in public groups", %{non_member: non_member} do
      huddls = Huddl |> Ash.read!(actor: non_member)
      titles = Enum.map(huddls, & &1.title)

      assert titles == ["Public Huddl in Public Group"]
    end

    test "unauthenticated users can only see public huddls in public groups" do
      huddls = Huddl |> Ash.read!()
      titles = Enum.map(huddls, & &1.title)

      assert titles == ["Public Huddl in Public Group"]
    end
  end

  describe "virtual link visibility" do
    setup do
      owner = generate(user(role: :user))
      member = generate(user(role: :user))
      non_member = generate(user(role: :user))

      group = generate(group(is_public: true, owner_id: owner.id, actor: owner))
      generate(group_member(group_id: group.id, user_id: member.id, role: :member, actor: owner))

      virtual_huddl =
        generate(
          huddl(
            event_type: :virtual,
            virtual_link: "https://zoom.us/j/secret123",
            group_id: group.id,
            creator_id: owner.id,
            is_private: false,
            actor: owner
          )
        )

      %{
        owner: owner,
        member: member,
        non_member: non_member,
        group: group,
        virtual_huddl: virtual_huddl
      }
    end

    test "members can see virtual links after RSVP", %{
      member: member,
      virtual_huddl: virtual_huddl
    } do
      Huddlz.Communities.rsvp_huddl!(virtual_huddl, actor: member)

      result =
        Huddlz.Communities.get_huddl!(virtual_huddl.id,
          actor: member,
          load: :visible_virtual_link
        )

      assert result.visible_virtual_link == "https://zoom.us/j/secret123"
      assert result.virtual_link == "https://zoom.us/j/secret123"
    end

    test "members cannot see virtual links without RSVP", %{
      member: member,
      virtual_huddl: virtual_huddl
    } do
      result =
        Huddlz.Communities.get_huddl!(virtual_huddl.id,
          actor: member,
          load: :visible_virtual_link
        )

      assert result.visible_virtual_link == nil
      assert %Ash.ForbiddenField{} = result.virtual_link
    end

    test "waitlisted members cannot see virtual links until they are promoted", %{
      owner: owner,
      member: member,
      virtual_huddl: virtual_huddl
    } do
      Huddlz.Communities.update_huddl!(virtual_huddl, %{max_attendees: 1}, actor: owner)

      Huddlz.Communities.join_waitlist_huddl!(virtual_huddl, actor: member)

      assert visible_virtual_link(virtual_huddl, member) == nil

      assert %Ash.ForbiddenField{} =
               Huddlz.Communities.get_huddl!(virtual_huddl.id, actor: member).virtual_link

      Huddlz.Communities.cancel_rsvp_huddl!(virtual_huddl, actor: owner)

      assert visible_virtual_link(virtual_huddl, member) == "https://zoom.us/j/secret123"

      Huddlz.Communities.cancel_rsvp_huddl!(virtual_huddl, actor: member)

      assert visible_virtual_link(virtual_huddl, member) == nil

      assert %Ash.ForbiddenField{} =
               Huddlz.Communities.get_huddl!(virtual_huddl.id, actor: member).virtual_link
    end

    test "group organizers can see virtual links without an RSVP", %{
      owner: owner,
      non_member: organizer,
      group: group,
      virtual_huddl: virtual_huddl
    } do
      generate(
        group_member(
          group_id: group.id,
          user_id: organizer.id,
          role: :organizer,
          actor: owner
        )
      )

      assert Huddlz.Communities.get_huddl!(virtual_huddl.id, actor: organizer).virtual_link ==
               "https://zoom.us/j/secret123"

      assert visible_virtual_link(virtual_huddl, organizer) ==
               "https://zoom.us/j/secret123"
    end

    test "cancelling a huddl hides links from confirmed attendees and organizers", %{
      owner: owner,
      member: member,
      virtual_huddl: virtual_huddl
    } do
      Huddlz.Communities.rsvp_huddl!(virtual_huddl, actor: member)

      assert visible_virtual_link(virtual_huddl, member) == "https://zoom.us/j/secret123"
      assert visible_virtual_link(virtual_huddl, owner) == "https://zoom.us/j/secret123"

      cancelled = Huddlz.Communities.cancel_huddl!(virtual_huddl, "Cancelled", actor: owner)

      assert %Ash.ForbiddenField{} =
               Huddlz.Communities.get_huddl!(cancelled.id, actor: member).virtual_link

      assert visible_virtual_link(cancelled, member) == nil
      assert visible_virtual_link(cancelled, owner) == nil
    end

    test "the link is withdrawn from everyone once the huddl has ended", %{
      owner: owner,
      member: member,
      virtual_huddl: virtual_huddl
    } do
      Huddlz.Communities.rsvp_huddl!(virtual_huddl, actor: member)

      assert visible_virtual_link(virtual_huddl, member) == "https://zoom.us/j/secret123"

      ended =
        Ash.Seed.update!(virtual_huddl, %{
          starts_at: DateTime.add(DateTime.utc_now(), -2, :hour),
          ends_at: DateTime.add(DateTime.utc_now(), -1, :hour)
        })

      assert %Ash.ForbiddenField{} =
               Huddlz.Communities.get_huddl!(ended.id, actor: member).virtual_link

      assert visible_virtual_link(ended, member) == nil
      assert visible_virtual_link(ended, owner) == nil
    end

    test "organizers can read and edit a draft link without exposing attendee access", %{
      owner: owner,
      group: group
    } do
      draft =
        generate(
          huddl(
            group_id: group.id,
            creator_id: owner.id,
            actor: owner,
            lifecycle_state: :draft,
            event_type: :virtual,
            virtual_link: "https://example.com/draft"
          )
        )

      draft = Huddlz.Communities.get_huddl!(draft.id, actor: owner, load: :visible_virtual_link)
      assert draft.virtual_link == "https://example.com/draft"
      assert draft.visible_virtual_link == nil

      updated =
        Huddlz.Communities.update_huddl!(draft, %{virtual_link: "https://example.com/edited"},
          actor: owner
        )

      assert updated.virtual_link == "https://example.com/edited"
    end

    test "hybrid access is hidden on direct reads until waitlist promotion", %{
      owner: owner,
      member: member,
      group: group
    } do
      hybrid =
        generate(
          huddl(
            group_id: group.id,
            creator_id: owner.id,
            actor: owner,
            event_type: :hybrid,
            virtual_link: "https://example.com/hybrid",
            max_attendees: 1
          )
        )

      Huddlz.Communities.join_waitlist_huddl!(hybrid, actor: member)

      assert %Ash.ForbiddenField{} =
               Huddlz.Communities.get_huddl!(hybrid.id, actor: member).virtual_link

      Huddlz.Communities.cancel_rsvp_huddl!(hybrid, actor: owner)

      assert Huddlz.Communities.get_huddl!(hybrid.id, actor: member).virtual_link ==
               "https://example.com/hybrid"

      assert visible_virtual_link(hybrid, member) == "https://example.com/hybrid"
    end

    test "non-members cannot see virtual links", %{
      non_member: non_member,
      virtual_huddl: virtual_huddl
    } do
      result =
        Huddlz.Communities.get_huddl!(virtual_huddl.id,
          actor: non_member,
          load: :visible_virtual_link
        )

      assert result.visible_virtual_link == nil
      assert %Ash.ForbiddenField{} = result.virtual_link
    end

    test "unauthenticated users cannot see virtual links", %{virtual_huddl: virtual_huddl} do
      result =
        Huddlz.Communities.get_huddl!(virtual_huddl.id, load: :visible_virtual_link)

      assert result.visible_virtual_link == nil
      assert %Ash.ForbiddenField{} = result.virtual_link
    end
  end

  defp visible_virtual_link(huddl, actor) do
    Huddlz.Communities.get_huddl!(huddl.id, actor: actor, load: :visible_virtual_link)
    |> Map.fetch!(:visible_virtual_link)
  end

  describe "update and destroy authorization" do
    setup do
      owner = generate(user(role: :user))
      organizer = generate(user(role: :user))
      member = generate(user(role: :user))
      admin = generate(user(role: :admin))

      {group, _} =
        generate_group_with_members(
          owner: owner,
          group: [is_public: true],
          members: [
            %{user: organizer, role: :organizer},
            %{user: member, role: :member}
          ]
        )

      huddl =
        generate(
          huddl(
            group_id: group.id,
            creator_id: owner.id,
            title: "Original Title",
            actor: owner
          )
        )

      %{
        owner: owner,
        organizer: organizer,
        member: member,
        admin: admin,
        group: group,
        huddl: huddl
      }
    end

    test "owner can update huddl", %{owner: owner, huddl: huddl} do
      assert {:ok, updated} =
               huddl
               |> Ash.Changeset.for_update(:update, %{title: "Updated by Owner"}, actor: owner)
               |> Ash.update()

      assert updated.title == "Updated by Owner"
    end

    test "organizer can update huddl", %{organizer: organizer, huddl: huddl} do
      assert {:ok, updated} =
               huddl
               |> Ash.Changeset.for_update(:update, %{title: "Updated by Organizer"},
                 actor: organizer
               )
               |> Ash.update()

      assert updated.title == "Updated by Organizer"
    end

    test "member cannot update huddl", %{member: member, huddl: huddl} do
      assert {:error, %Ash.Error.Forbidden{}} =
               huddl
               |> Ash.Changeset.for_update(:update, %{title: "Updated by Member"}, actor: member)
               |> Ash.update()
    end

    test "owner can destroy a draft huddl", %{owner: owner, group: group} do
      draft =
        generate(
          huddl(
            group_id: group.id,
            creator_id: owner.id,
            actor: owner,
            lifecycle_state: :draft
          )
        )

      assert :ok = Ash.destroy(draft, actor: owner)
    end

    test "organizer can destroy a draft huddl", %{
      owner: owner,
      organizer: organizer,
      group: group
    } do
      draft =
        generate(
          huddl(
            group_id: group.id,
            creator_id: owner.id,
            actor: owner,
            lifecycle_state: :draft
          )
        )

      assert :ok = Ash.destroy(draft, actor: organizer)
    end

    test "member cannot destroy huddl", %{member: member, huddl: huddl} do
      assert {:error, %Ash.Error.Forbidden{}} = Ash.destroy(huddl, actor: member)
    end

    test "rejects description over 5000 characters", %{owner: owner, group: group} do
      long_desc = String.duplicate("a", 5001)

      assert {:error, _} =
               Huddl
               |> Ash.Changeset.for_create(:create, %{
                 title: "Test Huddl",
                 description: long_desc,
                 event_type: :virtual,
                 starts_at: DateTime.add(DateTime.utc_now(), 7, :day),
                 ends_at: DateTime.add(DateTime.utc_now(), 7 * 24 * 3600 + 3600, :second),
                 group_id: group.id
               })
               |> Ash.create(actor: owner)
    end

    test "rejects physical_location over 500 characters", %{owner: owner, group: group} do
      long_loc = String.duplicate("a", 501)

      assert {:error, _} =
               Huddl
               |> Ash.Changeset.for_create(:create, %{
                 title: "Test Huddl",
                 physical_location: long_loc,
                 event_type: :in_person,
                 starts_at: DateTime.add(DateTime.utc_now(), 7, :day),
                 ends_at: DateTime.add(DateTime.utc_now(), 7 * 24 * 3600 + 3600, :second),
                 group_id: group.id
               })
               |> Ash.create(actor: owner)
    end

    test "rejects virtual_link over 2048 characters", %{owner: owner, group: group} do
      long_link = "https://example.com/" <> String.duplicate("a", 2029)

      assert {:error, _} =
               Huddl
               |> Ash.Changeset.for_create(:create, %{
                 title: "Test Huddl",
                 virtual_link: long_link,
                 event_type: :virtual,
                 starts_at: DateTime.add(DateTime.utc_now(), 7, :day),
                 ends_at: DateTime.add(DateTime.utc_now(), 7 * 24 * 3600 + 3600, :second),
                 group_id: group.id
               })
               |> Ash.create(actor: owner)
    end

    test "admin cannot update or destroy a huddl they do not organize", %{
      admin: admin,
      huddl: huddl
    } do
      assert {:error, %Ash.Error.Forbidden{}} =
               huddl
               |> Ash.Changeset.for_update(:update, %{title: "Updated by Admin"}, actor: admin)
               |> Ash.update()

      assert {:error, %Ash.Error.Forbidden{}} = Ash.destroy(huddl, actor: admin)
    end
  end
end
