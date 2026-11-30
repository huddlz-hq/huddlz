defmodule Huddlz.Communities.GroupTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Communities
  alias Huddlz.Communities.Group

  setup do
    stub_geocode(%{latitude: 29.9012, longitude: -81.3124})
    :ok
  end

  describe "group creation slug" do
    test "auto-generates slug from name when slug arg is omitted" do
      actor = generate(user())

      {:ok, group} =
        Group
        |> Ash.Changeset.for_create(
          :create_group,
          %{
            name: "Slug From Name Test",
            description: "x",
            location: "Saint Augustine, FL",
            time_zone: "America/New_York",
            is_public: true
          }
        )
        |> Ash.create(actor: actor)

      assert group.slug == Slug.slugify("Slug From Name Test")
    end

    test "preserves a caller-supplied slug" do
      actor = generate(user())

      {:ok, group} =
        Group
        |> Ash.Changeset.for_create(
          :create_group,
          %{
            name: "Custom Slug Test",
            description: "x",
            location: "Saint Augustine, FL",
            time_zone: "America/New_York",
            is_public: true,
            slug: "i-picked-this"
          }
        )
        |> Ash.create(actor: actor)

      assert group.slug == "i-picked-this"
    end

    test "blank slug arg falls through to name-derived" do
      actor = generate(user())

      {:ok, group} =
        Group
        |> Ash.Changeset.for_create(
          :create_group,
          %{
            name: "Blank Slug Test",
            description: "x",
            location: "Saint Augustine, FL",
            time_zone: "America/New_York",
            is_public: true,
            slug: ""
          }
        )
        |> Ash.create(actor: actor)

      assert group.slug == Slug.slugify("Blank Slug Test")
    end

    test "refuses a caller-supplied slug with other characters" do
      actor = generate(user())

      for slug <- ["Under_Score", "UPPER", "has space", "a/b", "a.b", "café", "a%2Fb", "🔥"] do
        assert {:error, error} = create_group(actor, %{name: "Refused #{slug}", slug: slug})

        assert slug_messages(error) == ["Use only lowercase letters, numbers, and hyphens"],
               "expected #{inspect(slug)} to be refused"
      end
    end

    test "limits a caller-supplied slug to 255 characters" do
      actor = generate(user())
      longest = String.duplicate("a", 255)

      assert {:ok, group} = create_group(actor, %{name: "Longest Slug", slug: longest})
      assert group.slug == longest

      assert {:error, error} =
               create_group(actor, %{name: "Too Long Slug", slug: longest <> "a"})

      assert slug_messages(error) == ["Must be at most 255 characters"]
    end

    test "a slug derived from a name always follows the rule" do
      actor = generate(user())

      names = [
        # Each character transliterates to several letters.
        String.duplicate("壮", 100),
        String.duplicate("щ", 100),
        # Three code points that read as a single character.
        "กำำ",
        # Control characters pass through transliteration untouched.
        "Bell\aClub\e",
        "\a Ring \a Circle",
        "  --Hyphens--  and__underscores  "
      ]

      for name <- names do
        assert {:ok, group} = create_group(actor, %{name: name})
        assert group.slug =~ ~r/\A[a-z0-9]+(-[a-z0-9]+)*\z/, "derived #{inspect(group.slug)}"
        assert String.length(group.slug) <= 255
      end
    end

    test "a name with nothing to derive a slug from is refused on the name" do
      actor = generate(user())

      for name <- ["🔥🔥🔥", "!!!", "\a\a\a"] do
        assert {:error, error} = create_group(actor, %{name: name})
        assert "Must include a letter or number" in messages(error, :name)
      end

      assert {:ok, group} = create_group(actor, %{name: "🔥🔥🔥", slug: "fire"})
      assert group.slug == "fire"
    end
  end

  describe "group slug on update" do
    test "applies the same rule" do
      owner = generate(user())
      group = generate(group(actor: owner))

      assert {:error, error} = update_details(group, %{slug: "Not_Allowed"}, owner)

      assert slug_messages(error) == ["Use only lowercase letters, numbers, and hyphens"]

      assert {:error, error} =
               update_details(group, %{slug: String.duplicate("a", 256)}, owner)

      assert slug_messages(error) == ["Must be at most 255 characters"]

      assert {:ok, updated} = update_details(group, %{slug: "an-allowed-slug"}, owner)

      assert updated.slug == "an-allowed-slug"
    end
  end

  defp create_group(actor, attrs) do
    Group
    |> Ash.Changeset.for_create(
      :create_group,
      Map.merge(
        %{
          description: "x",
          location: "Saint Augustine, FL",
          time_zone: "America/New_York",
          is_public: true
        },
        attrs
      )
    )
    |> Ash.create(actor: actor)
  end

  defp update_details(group, attrs, actor) do
    group
    |> Ash.Changeset.for_update(:update_details, attrs, actor: actor)
    |> Ash.update()
  end

  defp slug_messages(error), do: messages(error, :slug)

  defp messages(%Ash.Error.Invalid{errors: errors}, field) do
    for %{field: ^field, message: message} <- errors, do: message
  end

  describe "group creation" do
    test "admin users can create groups" do
      admin_user = generate(user(role: :admin))

      # Admin should be able to create a group
      {:ok, group} =
        Group
        |> Ash.Changeset.for_create(:create_group, %{
          name: "Admin Created Group",
          description: "A test group created by an admin",
          location: "Saint Augustine, FL",
          time_zone: "America/New_York",
          is_public: true
        })
        |> Ash.create(actor: admin_user)

      assert to_string(group.name) == "Admin Created Group"
      assert group.owner_id == admin_user.id
    end

    test "users can create groups" do
      verified_user = generate(user(role: :user))

      # Verified user should be able to create a group
      {:ok, group} =
        Group
        |> Ash.Changeset.for_create(:create_group, %{
          name: "Verified Created Group",
          description: "A test group created by a user",
          location: "Saint Augustine, FL",
          time_zone: "America/New_York",
          is_public: true
        })
        |> Ash.create(actor: verified_user)

      assert to_string(group.name) == "Verified Created Group"
      assert group.owner_id == verified_user.id
    end

    test "all users can create groups" do
      regular_user = generate(user(role: :user))

      # All users can now create groups
      assert {:ok, group} =
               Group
               |> Ash.Changeset.for_create(:create_group, %{
                 name: "Regular Created Group",
                 description: "A test group created by a user",
                 location: "Saint Augustine, FL",
                 time_zone: "America/New_York",
                 is_public: true
               })
               |> Ash.create(actor: regular_user)

      assert to_string(group.name) == "Regular Created Group"
    end
  end

  describe "group visibility and member access" do
    test "anyone can read public groups" do
      public_group = generate(group(is_public: true))
      # All users should be able to read the public group
      admin_user = generate(user(role: :admin))
      {:ok, _} = Ash.get(Group, public_group.id, actor: admin_user)

      verified_user = generate(user(role: :user))
      {:ok, _} = Ash.get(Group, public_group.id, actor: verified_user)

      regular_user = generate(user(role: :user))
      {:ok, _} = Ash.get(Group, public_group.id, actor: regular_user)
    end

    test "admin cannot read private groups without membership" do
      private_group = generate(group(is_public: false))

      # Platform administration does not grant membership.
      admin_user = generate(user(role: :admin))
      assert {:error, _} = Ash.get(Group, private_group.id, actor: admin_user)
    end

    test "non-admin cannot see private groups" do
      private_group = generate(group(is_public: false))

      # Regular user should not be able to read the private group
      regular_user = generate(user(role: :user))

      assert {:error, _error} =
               Ash.get(Group, private_group.id, actor: regular_user)
    end

    test "members of private group can see the group" do
      owner = generate(user(role: :user))
      private_group = generate(group(is_public: false, owner_id: owner.id, actor: owner))

      # Regular user should not be able to read the private group
      regular_user = generate(user(role: :user))

      _group_membership =
        generate(group_member(group_id: private_group.id, user_id: regular_user.id, actor: owner))

      assert {:ok, _} = Ash.get(Group, private_group.id, actor: regular_user)
    end

    test "all users can be assigned as owner" do
      regular_user = generate(user())

      # All users can now create groups and be owners
      assert {:ok, group} =
               Group
               |> Ash.Changeset.for_create(:create_group, %{
                 name: "User Owned Group",
                 description: "A group owned by a regular user",
                 location: "Saint Augustine, FL",
                 time_zone: "America/New_York",
                 is_public: true
               })
               |> Ash.create(actor: regular_user)

      assert group.owner_id == regular_user.id
    end

    test "all users can be assigned as organizer" do
      owner = generate(user(role: :user))
      public_group = generate(group(is_public: true, owner_id: owner.id, actor: owner))
      _verified_user = generate(user(role: :user))
      regular_user2 = generate(user(role: :user))
      # All users can now be organizers
      {:ok, _member} =
        Huddlz.Communities.GroupMember
        |> Ash.Changeset.for_create(:add_member, %{
          group_id: public_group.id,
          user_id: regular_user2.id,
          role: "organizer"
        })
        |> Ash.create(actor: owner)
    end

    test "member visibility follows access control rules for public groups" do
      # Create users
      owner = generate(user(role: :user))
      verified_member = generate(user(role: :user))
      organizer = generate(user(role: :user))
      regular_non_member = generate(user(role: :user))
      regular_member = generate(user(role: :user))
      verified_non_member = generate(user(role: :user))

      # Create public group
      public_group = generate(group(is_public: true, owner_id: owner.id, actor: owner))

      # Add members
      generate(
        group_member(
          group_id: public_group.id,
          user_id: verified_member.id,
          role: "member",
          actor: owner
        )
      )

      generate(
        group_member(
          group_id: public_group.id,
          user_id: organizer.id,
          role: "organizer",
          actor: owner
        )
      )

      generate(
        group_member(
          group_id: public_group.id,
          user_id: regular_member.id,
          role: "member",
          actor: owner
        )
      )

      # Only members can see member lists
      members_owner =
        Huddlz.Communities.GroupMember
        |> Ash.Query.for_read(:get_by_group, %{group_id: public_group.id})
        |> Ash.read!(actor: owner)

      members_organizer =
        Huddlz.Communities.GroupMember
        |> Ash.Query.for_read(:get_by_group, %{group_id: public_group.id})
        |> Ash.read!(actor: organizer)

      members_verified =
        Huddlz.Communities.GroupMember
        |> Ash.Query.for_read(:get_by_group, %{group_id: public_group.id})
        |> Ash.read!(actor: verified_member)

      # Non-members cannot see members of public groups
      verified_non_member_view =
        Huddlz.Communities.GroupMember
        |> Ash.Query.for_read(:get_by_group, %{group_id: public_group.id})
        |> Ash.read!(actor: verified_non_member)

      # Members should see the same member list (owner + organizer + verified_member + regular_member = 4)
      assert length(members_owner) == 4
      assert length(members_organizer) == 4
      assert length(members_verified) == 4
      # Non-members see empty list
      assert verified_non_member_view == []

      # Regular members can see members
      regular_member_result =
        Huddlz.Communities.GroupMember
        |> Ash.Query.for_read(:get_by_group, %{group_id: public_group.id})
        |> Ash.read!(actor: regular_member)

      assert length(regular_member_result) == 4

      # Non-members cannot see members
      regular_non_member_result =
        Huddlz.Communities.GroupMember
        |> Ash.Query.for_read(:get_by_group, %{group_id: public_group.id})
        |> Ash.read!(actor: regular_non_member)

      assert regular_non_member_result == []
    end

    test "member visibility follows access control rules for private groups" do
      # Create users
      owner = generate(user(role: :user))
      verified_member = generate(user(role: :user))
      organizer = generate(user(role: :user))
      regular_member = generate(user(role: :user))
      verified_non_member = generate(user(role: :user))
      regular_non_member = generate(user(role: :user))

      # Create private group
      private_group = generate(group(is_public: false, owner_id: owner.id, actor: owner))
      # Add members to private group
      generate(
        group_member(
          group_id: private_group.id,
          user_id: verified_member.id,
          role: "member",
          actor: owner
        )
      )

      generate(
        group_member(
          group_id: private_group.id,
          user_id: organizer.id,
          role: "organizer",
          actor: owner
        )
      )

      generate(
        group_member(
          group_id: private_group.id,
          user_id: regular_member.id,
          role: "member",
          actor: owner
        )
      )

      # Owner can see all members
      members_owner =
        Huddlz.Communities.GroupMember
        |> Ash.Query.for_read(:get_by_group, %{group_id: private_group.id})
        |> Ash.read!(actor: owner)

      # Organizer can see all members
      members_organizer =
        Huddlz.Communities.GroupMember
        |> Ash.Query.for_read(:get_by_group, %{group_id: private_group.id})
        |> Ash.read!(actor: organizer)

      # Verified member can see all members
      members_verified =
        Huddlz.Communities.GroupMember
        |> Ash.Query.for_read(:get_by_group, %{group_id: private_group.id})
        |> Ash.read!(actor: verified_member)

      # All should see the same member list
      assert length(members_owner) == 4
      assert length(members_organizer) == 4
      assert length(members_verified) == 4

      # Regular member can now see members
      regular_member_result =
        Huddlz.Communities.GroupMember
        |> Ash.Query.for_read(:get_by_group, %{group_id: private_group.id})
        |> Ash.read!(actor: regular_member)

      assert length(regular_member_result) == 4

      # Verified non-member should not be able to see members of private groups
      verified_non_member_result =
        Huddlz.Communities.GroupMember
        |> Ash.Query.for_read(:get_by_group, %{group_id: private_group.id})
        |> Ash.read!(actor: verified_non_member)

      assert verified_non_member_result == []

      # Regular non-member should not be able to see members
      regular_non_member_result =
        Huddlz.Communities.GroupMember
        |> Ash.Query.for_read(:get_by_group, %{group_id: private_group.id})
        |> Ash.read!(actor: regular_non_member)

      assert regular_non_member_result == []
    end
  end

  describe "get_organizable" do
    # Regression: admins used to be auto-included here via a `role == :admin`
    # filter clause, which flooded the v3 sidebar with every group in the DB.
    # The admin override now lives in OrganizeLive's per-slug auth helper, not
    # in the list query — so this action returns only groups the actor truly
    # organizes, even for admins.

    test "returns groups the actor owns" do
      owner = generate(user(role: :user))
      mine = generate(group(is_public: true, owner_id: owner.id, actor: owner))
      _theirs = generate(group(is_public: true))

      result = Communities.get_organizable_groups!(actor: owner)

      assert Enum.map(result, & &1.id) == [mine.id]
    end

    test "returns groups the actor is an :organizer member of" do
      owner = generate(user(role: :user))
      co = generate(user(role: :user))
      group = generate(group(is_public: true, owner_id: owner.id, actor: owner))

      generate(
        group_member(
          group_id: group.id,
          user_id: co.id,
          role: "organizer",
          actor: owner
        )
      )

      result = Communities.get_organizable_groups!(actor: co)

      assert Enum.map(result, & &1.id) == [group.id]
    end

    test "does NOT auto-include every group for admins" do
      admin = generate(user(role: :admin))
      _strangers_group = generate(group(is_public: true))

      result = Communities.get_organizable_groups!(actor: admin)

      assert result == [],
             "admins should only see groups they actually organize in this list, not every group in the DB"
    end

    test "admins still see groups they organize themselves" do
      admin = generate(user(role: :admin))
      mine = generate(group(is_public: true, owner_id: admin.id, actor: admin))
      _strangers_group = generate(group(is_public: true))

      result = Communities.get_organizable_groups!(actor: admin)

      assert Enum.map(result, & &1.id) == [mine.id]
    end

    test "excludes groups where the actor is only a :member" do
      owner = generate(user(role: :user))
      member = generate(user(role: :user))
      group = generate(group(is_public: true, owner_id: owner.id, actor: owner))

      generate(
        group_member(
          group_id: group.id,
          user_id: member.id,
          role: "member",
          actor: owner
        )
      )

      result = Communities.get_organizable_groups!(actor: member)

      assert result == []
    end
  end

  describe "get_for_organize" do
    # Backs the per-slug auth check in OrganizeLive: succeeds when the actor
    # can manage the group (owner, :organizer member, or admin via the
    # resource-level bypass), and returns NotFound otherwise — the action is
    # `get? true`, so policy-filtered rows surface as `Ash.Error.Query.NotFound`
    # under the default `not_found_error?: true`. The LiveView treats both
    # success-with-wrong-shape and error as "not organizable".

    test "owner gets their group" do
      owner = generate(user(role: :user))
      group = generate(group(is_public: true, owner_id: owner.id, actor: owner))

      assert {:ok, %Group{id: id}} =
               Communities.get_group_for_organize(group.slug, actor: owner)

      assert id == group.id
    end

    test ":organizer member gets the group" do
      owner = generate(user(role: :user))
      co = generate(user(role: :user))
      group = generate(group(is_public: true, owner_id: owner.id, actor: owner))

      generate(
        group_member(
          group_id: group.id,
          user_id: co.id,
          role: "organizer",
          actor: owner
        )
      )

      assert {:ok, %Group{id: id}} =
               Communities.get_group_for_organize(group.slug, actor: co)

      assert id == group.id
    end

    test "regular :member is excluded" do
      owner = generate(user(role: :user))
      member = generate(user(role: :user))
      group = generate(group(is_public: true, owner_id: owner.id, actor: owner))

      generate(
        group_member(
          group_id: group.id,
          user_id: member.id,
          role: "member",
          actor: owner
        )
      )

      assert {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Query.NotFound{}]}} =
               Communities.get_group_for_organize(group.slug, actor: member)
    end

    test "non-member of a public group is excluded" do
      owner = generate(user(role: :user))
      stranger = generate(user(role: :user))
      group = generate(group(is_public: true, owner_id: owner.id, actor: owner))

      assert {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Query.NotFound{}]}} =
               Communities.get_group_for_organize(group.slug, actor: stranger)
    end

    test "non-member of a private group is excluded" do
      owner = generate(user(role: :user))
      stranger = generate(user(role: :user))
      group = generate(group(is_public: false, owner_id: owner.id, actor: owner))

      assert {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Query.NotFound{}]}} =
               Communities.get_group_for_organize(group.slug, actor: stranger)
    end

    test "admin cannot open the workspace of a group they do not organize" do
      # The organizer workspace is management, not reading: an administrator
      # gets in only through a group role of their own.
      admin = generate(user(role: :admin))
      owner = generate(user(role: :user))
      group = generate(group(is_public: true, owner_id: owner.id, actor: owner))

      assert {:error, _} = Communities.get_group_for_organize(group.slug, actor: admin)
    end

    test "unknown slug returns NotFound" do
      actor = generate(user(role: :user))

      assert {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Query.NotFound{}]}} =
               Communities.get_group_for_organize("no-such-slug", actor: actor)
    end
  end

  describe "attribute constraints" do
    test "rejects description over 5000 characters" do
      owner = generate(user())
      long_desc = String.duplicate("a", 5001)

      assert {:error, _} =
               Group
               |> Ash.Changeset.for_create(:create_group, %{
                 name: "Test Group",
                 description: long_desc,
                 location: "Saint Augustine, FL",
                 time_zone: "America/New_York",
                 is_public: true
               })
               |> Ash.create(actor: owner)
    end

    test "rejects location over 500 characters" do
      owner = generate(user())
      long_loc = String.duplicate("a", 501)

      assert {:error, _} =
               Group
               |> Ash.Changeset.for_create(:create_group, %{
                 name: "Test Group",
                 location: long_loc,
                 time_zone: "America/New_York",
                 is_public: true
               })
               |> Ash.create(actor: owner)
    end
  end

  describe "group management" do
    setup do
      owner = generate(user(role: :user))
      other_user = generate(user(role: :user))
      group = generate(group(name: "Test Management Group", owner_id: owner.id, actor: owner))

      {:ok, %{owner: owner, other_user: other_user, group: group}}
    end

    test "owner can update group details", %{owner: owner, group: group} do
      # Update the group name
      {:ok, updated_group} =
        group
        |> Ash.Changeset.for_update(:update_details, %{
          name: "Updated Group Name"
        })
        |> Ash.update(actor: owner)

      assert to_string(updated_group.name) == "Updated Group Name"
    end

    test "non-owner cannot update group details", %{other_user: other_user, group: group} do
      # Non-owner should not be able to update the group
      {:error, %Ash.Error.Forbidden{}} =
        group
        |> Ash.Changeset.for_update(:update_details, %{
          name: "Unauthorized Update"
        })
        |> Ash.update(actor: other_user)
    end
  end

  describe "transfer_ownership" do
    setup do
      owner = generate(user(role: :user))
      group = generate(group(name: "Transfer Test", owner_id: owner.id, actor: owner))
      {:ok, %{owner: owner, group: group}}
    end

    test "owner can transfer ownership to an existing member", %{owner: owner, group: group} do
      new_owner = generate(user(role: :user))

      generate(
        group_member(
          group_id: group.id,
          user_id: new_owner.id,
          role: :member,
          actor: owner
        )
      )

      assert {:ok, transferred} =
               group
               |> Ash.Changeset.for_update(:transfer_ownership, %{new_owner_id: new_owner.id})
               |> Ash.update(actor: owner)

      assert transferred.owner_id == new_owner.id

      memberships =
        Huddlz.Communities.GroupMember
        |> Ash.Query.for_read(:get_by_group, %{group_id: group.id})
        |> Ash.read!(actor: new_owner)

      assert Enum.any?(memberships, &(&1.user_id == new_owner.id and &1.role == :owner))
      assert Enum.any?(memberships, &(&1.user_id == owner.id and &1.role == :organizer))

      assert {:ok, _} = Huddlz.Communities.get_group_for_organize(transferred.slug, actor: owner)
      refute Ash.can?({transferred, :update_details}, owner)
      refute Ash.can?({transferred, :transfer_ownership, %{new_owner_id: owner.id}}, owner)

      assert {:error, %Ash.Error.Forbidden{}} =
               Huddlz.Communities.transfer_group_ownership(transferred, owner.id, actor: owner)
    end

    test "owner cannot transfer ownership to a non-member", %{
      owner: owner,
      group: group
    } do
      new_owner = generate(user(role: :user))

      assert {:error, %Ash.Error.Invalid{}} =
               group
               |> Ash.Changeset.for_update(:transfer_ownership, %{new_owner_id: new_owner.id})
               |> Ash.update(actor: owner)

      assert Ash.get!(Group, group.id, authorize?: false).owner_id == owner.id
    end

    test "non-owner cannot transfer ownership", %{group: group} do
      owner = Ash.get!(Huddlz.Accounts.User, group.owner_id, authorize?: false)
      stranger = generate(user(role: :user))
      target = generate(user(role: :user))

      generate(
        group_member(
          group_id: group.id,
          user_id: target.id,
          role: :member,
          actor: owner
        )
      )

      assert {:error, %Ash.Error.Forbidden{}} =
               group
               |> Ash.Changeset.for_update(:transfer_ownership, %{new_owner_id: target.id})
               |> Ash.update(actor: stranger)
    end

    for role <- [:member, :organizer] do
      test "#{role} cannot transfer ownership", %{owner: owner, group: group} do
        member = generate(user(role: :user))

        generate(
          group_member(group_id: group.id, user_id: member.id, role: unquote(role), actor: owner)
        )

        refute Ash.can?({group, :transfer_ownership, %{new_owner_id: member.id}}, member)

        assert {:error, %Ash.Error.Forbidden{}} =
                 Huddlz.Communities.transfer_group_ownership(group, member.id, actor: member)
      end
    end

    test "rejects transferring ownership to the existing owner", %{owner: owner, group: group} do
      assert {:error, %Ash.Error.Invalid{}} =
               group
               |> Ash.Changeset.for_update(:transfer_ownership, %{new_owner_id: owner.id})
               |> Ash.update(actor: owner)
    end

    test "set_role action is forbidden through normal authorization", %{
      group: group,
      owner: owner
    } do
      member = generate(user(role: :user))

      {:ok, membership} =
        Huddlz.Communities.GroupMember
        |> Ash.Changeset.for_create(:add_member, %{
          group_id: group.id,
          user_id: member.id,
          role: :member
        })
        |> Ash.create(actor: owner)

      assert {:error, %Ash.Error.Forbidden{}} =
               membership
               |> Ash.Changeset.for_update(:set_role, %{role: :owner})
               |> Ash.update(actor: owner)
    end
  end

  describe "group search" do
    setup do
      # Create a user to own the groups
      owner = generate(user(role: :user))

      # Create some groups with distinctive names and descriptions for search testing
      {:ok, group1} =
        Group
        |> Ash.Changeset.for_create(:create_group, %{
          name: "Alpha Search Group",
          description: "This is the first test group for search",
          location: "Saint Augustine, FL",
          time_zone: "America/New_York",
          is_public: true
        })
        |> Ash.create(actor: owner)

      {:ok, group2} =
        Group
        |> Ash.Changeset.for_create(:create_group, %{
          name: "Beta Group",
          description: "This is a search test group with beta in the name",
          location: "Saint Augustine, FL",
          time_zone: "America/New_York",
          is_public: true
        })
        |> Ash.create(actor: owner)

      {:ok, group3} =
        Group
        |> Ash.Changeset.for_create(:create_group, %{
          name: "Gamma Group",
          description: "This group contains alpha in the description",
          location: "Saint Augustine, FL",
          time_zone: "America/New_York",
          is_public: true
        })
        |> Ash.create(actor: owner)

      {:ok, %{owner: owner, group1: group1, group2: group2, group3: group3}}
    end

    test "search finds groups by name", %{owner: owner} do
      result = Communities.search_groups!("Alpha", actor: owner)
      assert length(result) == 2
      assert hd(result).name |> to_string() == "Alpha Search Group"
    end

    test "search finds groups by description", %{owner: owner, group1: group1, group3: group3} do
      result = Communities.search_groups!("alpha", actor: owner)

      assert length(result) == 2
      group_ids = Enum.map(result, & &1.id) |> MapSet.new()

      # Verify both groups are found
      # Alpha in name
      assert MapSet.member?(group_ids, group1.id)
      # alpha in description
      assert MapSet.member?(group_ids, group3.id)
    end

    test "search with nil query returns all groups sorted by name", %{
      owner: owner,
      group1: group1,
      group2: group2,
      group3: group3
    } do
      result = Communities.search_groups!(nil, actor: owner)

      ids = Enum.map(result, & &1.id)
      assert group1.id in ids
      assert group2.id in ids
      assert group3.id in ids

      names = Enum.map(result, &to_string(&1.name))
      assert names == Enum.sort(names)
    end
  end

  describe ":get_joined action" do
    setup do
      member = generate(user(role: :user))
      stranger = generate(user(role: :user))

      owned = generate(group(name: "Owned by member", actor: member, is_public: true))

      joined =
        generate(group(name: "Joined by member", actor: stranger, is_public: true))

      generate(group_member(group_id: joined.id, user_id: member.id, actor: stranger))

      _untouched =
        generate(group(name: "Unrelated", actor: stranger, is_public: true))

      %{member: member, stranger: stranger, owned: owned, joined: joined}
    end

    test "returns groups the actor has joined", %{member: member, joined: joined} do
      result = Communities.get_joined_groups!(actor: member)

      assert Enum.map(result, & &1.id) == [joined.id]
    end

    test "excludes groups the actor owns", %{member: member, owned: owned} do
      result = Communities.get_joined_groups!(actor: member)

      refute Enum.any?(result, &(&1.id == owned.id))
    end

    test "excludes groups the actor has no relationship to", %{
      member: member,
      stranger: stranger
    } do
      # The "Unrelated" group is owned by stranger and member is not a member.
      member_results = Communities.get_joined_groups!(actor: member)
      stranger_results = Communities.get_joined_groups!(actor: stranger)

      refute Enum.any?(member_results, &(&1.name |> to_string() == "Unrelated"))
      # Stranger owns Unrelated, so it's also excluded from THEIR joined list
      refute Enum.any?(stranger_results, &(&1.name |> to_string() == "Unrelated"))
    end

    test "returns nothing for an actor with no memberships" do
      lonely = generate(user(role: :user))

      assert Communities.get_joined_groups!(actor: lonely) == []
    end
  end

  test "a group named for the page that creates groups takes the next address" do
    owner = generate(user())

    group =
      Huddlz.Communities.Group
      |> Ash.Changeset.for_create(
        :create_group,
        %{
          name: "New",
          description: "A group with an awkward name",
          location: "Tucson",
          latitude: 32.2226,
          longitude: -110.9747,
          time_zone: "America/Phoenix",
          is_public: true
        },
        actor: owner
      )
      |> Ash.create!()

    assert group.slug == "new-group"
  end
end
