defmodule Huddlz.Communities.Huddl.Changes.CopyFromHuddlTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Communities.Huddl

  @virtual_link "https://meet.example.com/pdx-elixir"

  setup do
    owner = generate(user(role: :user))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))

    source =
      generate(
        huddl(
          group_id: group.id,
          actor: owner,
          event_type: :virtual,
          virtual_link: @virtual_link,
          max_attendees: 30
        )
      )

    {:ok, %{owner: owner, group: group, source: source}}
  end

  describe "a huddl the actor may not copy" do
    test "gives an organizer of another group nothing, as if it did not exist", context do
      outsider = generate(user(role: :user))
      own_group = generate(group(owner_id: outsider.id, is_public: true, actor: outsider))

      assert_treated_as_missing(context.source, outsider, %{group_id: own_group.id})
    end

    test "gives a member of its group nothing, as if it did not exist", context do
      member = generate(user(role: :user))

      generate(
        group_member(
          group_id: context.group.id,
          user_id: member.id,
          role: "member",
          actor: context.owner
        )
      )

      assert_treated_as_missing(context.source, member, %{})
    end

    test "gives its owner nothing while their email address is unconfirmed", context do
      Ash.Seed.update!(context.owner, %{confirmed_at: nil})

      assert_treated_as_missing(context.source, context.owner, %{})
    end
  end

  test "an organizer of the source's group gets its details, online link included", context do
    organizer = generate(user(role: :user))

    generate(
      group_member(
        group_id: context.group.id,
        user_id: organizer.id,
        role: "organizer",
        actor: context.owner
      )
    )

    changeset = copy_changeset(context.source.id, organizer, %{})

    assert changeset.attributes.virtual_link == @virtual_link
    assert changeset.attributes.title == context.source.title
    assert changeset.attributes.group_id == context.group.id
  end

  defp assert_treated_as_missing(source, actor, input) do
    changeset = copy_changeset(source.id, actor, input)
    missing = copy_changeset(Ash.UUID.generate(), actor, input)

    assert comparable(changeset.attributes) == comparable(missing.attributes)
    assert changeset.context[:paper_trail_metadata] == missing.context[:paper_trail_metadata]
    assert error_messages(changeset) == error_messages(missing)
    assert {:copied_from_id, "could not be found"} in error_messages(changeset)
  end

  # Publishing stamps each changeset with its own moment.
  defp comparable(attributes), do: Map.delete(attributes, :published_at)

  defp copy_changeset(source_id, actor, input) do
    input =
      Map.merge(input, %{
        copied_from_id: source_id,
        date: Date.add(eastern_today(), 12),
        event_type: :virtual
      })

    Ash.Changeset.for_create(Huddl, :create, input, actor: actor)
  end

  defp error_messages(changeset) do
    changeset.errors |> Enum.map(&{&1.field, &1.message}) |> Enum.sort()
  end
end
