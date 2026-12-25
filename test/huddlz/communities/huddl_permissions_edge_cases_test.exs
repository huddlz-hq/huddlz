defmodule Huddlz.Communities.HuddlPermissionsEdgeCasesTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl

  setup do
    owner = generate(user())
    organizer = generate(user())
    member = generate(user())
    regular = generate(user())
    outsider = generate(user())

    # Groups are automatically created with owner membership
    public_group =
      generate(
        group(
          name: "Permission Edge Cases Public Group",
          is_public: true,
          owner_id: owner.id,
          actor: owner
        )
      )

    private_group =
      generate(
        group(
          name: "Permission Edge Cases Private Group",
          is_public: false,
          owner_id: owner.id,
          actor: owner
        )
      )

    # Add additional members to public group
    generate(
      group_member(
        group_id: public_group.id,
        user_id: organizer.id,
        role: :organizer,
        actor: owner
      )
    )

    generate(
      group_member(group_id: public_group.id, user_id: member.id, role: :member, actor: owner)
    )

    %{
      owner: owner,
      organizer: organizer,
      member: member,
      regular: regular,
      outsider: outsider,
      public_group: public_group,
      private_group: private_group
    }
  end

  describe "create huddl action" do
    test "regular member cannot create huddl", %{member: user, public_group: group} do
      assert {:error, %Ash.Error.Forbidden{}} =
               Huddl
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   title: "Member Huddl",
                   description: "Should fail",
                   starts_at: DateTime.utc_now() |> DateTime.add(1, :day),
                   ends_at: DateTime.utc_now() |> DateTime.add(2, :day),
                   event_type: :in_person,
                   group_location_id: address_book_location_id(group.id),
                   group_id: group.id
                 },
                 actor: user
               )
               |> Ash.create()
    end

    test "organizer can create huddl", %{organizer: user, public_group: group} do
      assert {:ok, huddl} =
               Huddl
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   title: "Organizer Huddl",
                   description: "Should succeed",
                   starts_at: DateTime.utc_now() |> DateTime.add(1, :day),
                   ends_at: DateTime.utc_now() |> DateTime.add(2, :day),
                   event_type: :virtual,
                   virtual_link: "https://zoom.us/j/organizer",
                   group_id: group.id
                 },
                 actor: user
               )
               |> Ash.create()

      assert huddl.title == "Organizer Huddl"
    end

    test "outsider cannot create huddl", %{outsider: user, public_group: group} do
      assert {:error, %Ash.Error.Forbidden{}} =
               Huddl
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   title: "Outsider Huddl",
                   description: "Should fail",
                   starts_at: DateTime.utc_now() |> DateTime.add(1, :day),
                   ends_at: DateTime.utc_now() |> DateTime.add(2, :day),
                   event_type: :in_person,
                   group_location_id: address_book_location_id(group.id),
                   group_id: group.id
                 },
                 actor: user
               )
               |> Ash.create()
    end

    test "rejects a supplied creator_id (not an accepted input)", %{
      owner: owner,
      outsider: outsider,
      public_group: group
    } do
      assert {:error, %Ash.Error.Invalid{}} =
               Huddl
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   title: "Spoof Attempt",
                   starts_at: DateTime.utc_now() |> DateTime.add(1, :day),
                   ends_at: DateTime.utc_now() |> DateTime.add(2, :day),
                   event_type: :virtual,
                   virtual_link: "https://zoom.us/j/spoof",
                   group_id: group.id,
                   creator_id: outsider.id
                 },
                 actor: owner
               )
               |> Ash.create()
    end

    test "derives the creator from the actor", %{owner: owner, public_group: group} do
      assert {:ok, huddl} =
               Huddl
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   title: "Authored Huddl",
                   starts_at: DateTime.utc_now() |> DateTime.add(1, :day),
                   ends_at: DateTime.utc_now() |> DateTime.add(2, :day),
                   event_type: :virtual,
                   virtual_link: "https://zoom.us/j/authored",
                   group_id: group.id
                 },
                 actor: owner
               )
               |> Ash.create()

      assert huddl.creator_id == owner.id
    end

    test "private group only allows owner or organizer to create huddl", %{
      private_group: group,
      owner: owner,
      organizer: organizer,
      member: member,
      outsider: outsider
    } do
      # Owner can create
      assert {:ok, _huddl} =
               Huddl
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   title: "Owner Private Huddl",
                   description: "Owner can create",
                   starts_at: DateTime.utc_now() |> DateTime.add(1, :day),
                   ends_at: DateTime.utc_now() |> DateTime.add(2, :day),
                   event_type: :in_person,
                   group_location_id: address_book_location_id(group.id),
                   group_id: group.id
                 },
                 actor: owner
               )
               |> Ash.create()

      # Organizer cannot create unless added as organizer in private group
      assert {:error, %Ash.Error.Forbidden{}} =
               Huddl
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   title: "Organizer Private Huddl",
                   description: "Should fail",
                   starts_at: DateTime.utc_now() |> DateTime.add(1, :day),
                   ends_at: DateTime.utc_now() |> DateTime.add(2, :day),
                   event_type: :in_person,
                   group_location_id: address_book_location_id(group.id),
                   group_id: group.id
                 },
                 actor: organizer
               )
               |> Ash.create()

      # Member cannot create
      assert {:error, %Ash.Error.Forbidden{}} =
               Huddl
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   title: "Member Private Huddl",
                   description: "Should fail",
                   starts_at: DateTime.utc_now() |> DateTime.add(1, :day),
                   ends_at: DateTime.utc_now() |> DateTime.add(2, :day),
                   event_type: :in_person,
                   group_location_id: address_book_location_id(group.id),
                   group_id: group.id
                 },
                 actor: member
               )
               |> Ash.create()

      # Outsider cannot create
      assert {:error, %Ash.Error.Forbidden{}} =
               Huddl
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   title: "Outsider Private Huddl",
                   description: "Should fail",
                   starts_at: DateTime.utc_now() |> DateTime.add(1, :day),
                   ends_at: DateTime.utc_now() |> DateTime.add(2, :day),
                   event_type: :in_person,
                   group_location_id: address_book_location_id(group.id),
                   group_id: group.id
                 },
                 actor: outsider
               )
               |> Ash.create()
    end
  end

  describe "update huddl action" do
    test "organizer can update huddl", %{organizer: user, public_group: group, owner: owner} do
      {:ok, huddl} =
        Huddl
        |> Ash.Changeset.for_create(
          :create,
          %{
            title: "Original Title",
            description: "To be updated",
            starts_at: DateTime.utc_now() |> DateTime.add(1, :day),
            ends_at: DateTime.utc_now() |> DateTime.add(2, :day),
            event_type: :in_person,
            group_location_id: address_book_location_id(group.id),
            group_id: group.id
          },
          actor: owner
        )
        |> Ash.create()

      assert {:ok, updated} =
               huddl
               |> Ash.Changeset.for_update(:update, %{title: "Updated by Organizer"}, actor: user)
               |> Ash.update()

      assert updated.title == "Updated by Organizer"
    end

    test "member cannot update huddl", %{member: user, public_group: group, owner: owner} do
      {:ok, huddl} =
        Huddl
        |> Ash.Changeset.for_create(
          :create,
          %{
            title: "Original Title",
            description: "To be updated",
            starts_at: DateTime.utc_now() |> DateTime.add(1, :day),
            ends_at: DateTime.utc_now() |> DateTime.add(2, :day),
            event_type: :in_person,
            group_location_id: address_book_location_id(group.id),
            group_id: group.id
          },
          actor: owner
        )
        |> Ash.create()

      assert {:error, %Ash.Error.Forbidden{}} =
               huddl
               |> Ash.Changeset.for_update(:update, %{title: "Updated by Member"}, actor: user)
               |> Ash.update()
    end
  end

  describe "running a group's huddlz" do
    test "is refused to everyone but the owner and organizers", ctx do
      %{owner: owner, organizer: organizer, public_group: group} = ctx

      upcoming = fn opts ->
        generate(huddl([group_id: group.id, creator_id: owner.id, actor: owner] ++ opts))
      end

      ended = fn -> generate(past_huddl(group_id: group.id, creator_id: owner.id)) end

      actions = [
        publish: fn actor -> Communities.publish_huddl(upcoming.(draft: true), actor: actor) end,
        cancel: fn actor -> Communities.cancel_huddl(upcoming.([]), nil, %{}, actor: actor) end,
        delete_draft: fn actor ->
          Communities.destroy_huddl(upcoming.(draft: true), actor: actor)
        end,
        record_turnout: fn actor ->
          Communities.record_turnout(ended.(), %{in_room: 3}, actor: actor)
        end,
        skip_turnout: fn actor -> Communities.skip_turnout(ended.(), actor: actor) end
      ]

      for {name, act} <- actions do
        for actor <- [nil, ctx.outsider, ctx.member] do
          assert {^name, {:error, %Ash.Error.Forbidden{}}} = {name, act.(actor)}
        end

        for actor <- [owner, organizer] do
          refute match?({:error, _}, act.(actor)), "#{name} should be allowed"
        end
      end
    end

    test "lists huddlz only to a signed-in owner or organizer", ctx do
      huddl =
        generate(huddl(group_id: ctx.public_group.id, creator_id: ctx.owner.id, actor: ctx.owner))

      for actor <- [ctx.owner, ctx.organizer] do
        assert [%{id: id}] = Communities.huddlz_for_organizer!(:live, actor: actor)
        assert id == huddl.id
      end

      for actor <- [ctx.member, ctx.outsider] do
        assert [] = Communities.huddlz_for_organizer!(:live, actor: actor)
      end

      # Signed out is refused, not answered with an empty list.
      assert {:error, %Ash.Error.Invalid{}} = Communities.huddlz_for_organizer(:live)
    end
  end

  describe "huddl validation edge cases" do
    test "hybrid event requires both physical location and virtual link", %{
      owner: user,
      public_group: group
    } do
      # Missing virtual_link
      assert {:error, %Ash.Error.Invalid{errors: errors}} =
               Huddl
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   title: "Hybrid Event",
                   description: "Missing virtual link",
                   starts_at: DateTime.utc_now() |> DateTime.add(1, :day),
                   ends_at: DateTime.utc_now() |> DateTime.add(2, :day),
                   event_type: :hybrid,
                   group_location_id: address_book_location_id(group.id),
                   group_id: group.id
                 },
                 actor: user
               )
               |> Ash.create()

      # The error must attach to the missing field only
      assert Enum.any?(errors, &(&1.field == :virtual_link))
      refute Enum.any?(errors, &(&1.field == :physical_location))
    end
  end
end
