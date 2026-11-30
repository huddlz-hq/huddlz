defmodule Huddlz.Communities.Huddl.SavedLocationScopeTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Communities

  test "an online huddl never carries an address book location" do
    owner = generate(user(role: :user))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))

    other_owner = generate(user(role: :user))
    other_group = generate(group(owner_id: other_owner.id, is_public: true, actor: other_owner))
    elsewhere = generate(group_location(group_id: other_group.id, actor: other_owner))

    huddl =
      generate(
        huddl(
          group_id: group.id,
          actor: owner,
          event_type: :virtual,
          virtual_link: "https://meet.example.com/online"
        )
      )

    updated = Communities.update_huddl!(huddl, %{group_location_id: elsewhere.id}, actor: owner)

    assert is_nil(updated.group_location_id)
    assert is_nil(Ash.load!(updated, :location_name, authorize?: false).location_name)
  end

  test "a huddl names only a location of its own group" do
    owner = generate(user(role: :user))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    here = generate(group_location(group_id: group.id, actor: owner))

    other_owner = generate(user(role: :user))
    other_group = generate(group(owner_id: other_owner.id, is_public: true, actor: other_owner))
    elsewhere = generate(group_location(group_id: other_group.id, actor: other_owner))

    huddl =
      generate(
        huddl(
          group_id: group.id,
          actor: owner,
          event_type: :in_person,
          group_location_id: here.id
        )
      )

    assert Ash.load!(huddl, :location_name, actor: owner).location_name == here.name

    # No action stores another group's location; this row stands for one
    # written before that was checked.
    stray = Ash.Seed.update!(huddl, %{group_location_id: elsewhere.id})

    assert is_nil(Ash.load!(stray, :location_name, actor: owner).location_name)
  end
end
