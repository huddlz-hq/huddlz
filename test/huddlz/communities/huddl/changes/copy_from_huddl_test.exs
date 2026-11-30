defmodule Huddlz.Communities.Huddl.Changes.CopyFromHuddlTest do
  use Huddlz.DataCase, async: true

  import Ecto.Query, only: [where: 2]

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.Changes.CopyFromHuddl
  alias Huddlz.Communities.HuddlCoverImage

  @virtual_link "https://meet.example.com/pdx-elixir"
  @rotated_link "https://meet.example.com/pdx-elixir-rotated"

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

    test "gives an organizer nothing while their email address is unconfirmed", context do
      organizer = generate(user(role: :user))

      generate(
        group_member(
          group_id: context.group.id,
          user_id: organizer.id,
          role: "organizer",
          actor: context.owner
        )
      )

      Ash.Seed.update!(organizer, %{confirmed_at: nil})

      assert_treated_as_missing(context.source, organizer, %{})
    end

    test "gives an owner nothing once the group is archived", context do
      Ash.Seed.update!(context.group, %{archived_at: DateTime.utc_now()})

      assert_treated_as_missing(context.source, context.owner, %{})
    end
  end

  describe "consistent read and authorization" do
    test "cannot hand a newly promoted organizer a meeting link replaced before promotion",
         context do
      member = generate(user(role: :user))

      membership =
        generate(
          group_member(
            group_id: context.group.id,
            user_id: member.id,
            role: "member",
            actor: context.owner
          )
        )

      changeset =
        on_first_huddl_read(
          fn ->
            Communities.update_huddl!(
              context.source,
              %{virtual_link: @rotated_link},
              actor: context.owner
            )

            Communities.change_member_role!(membership, :organizer, actor: context.owner)
          end,
          fn -> copy_changeset(context.source.id, member, %{}) end
        )

      refute changeset.attributes[:virtual_link] == @virtual_link
      assert {:copied_from_id, "could not be found"} in error_messages(changeset)
    end

    test "cannot hand a newly confirmed owner a meeting link replaced before confirmation",
         context do
      Ash.Seed.update!(context.owner, %{confirmed_at: nil})

      changeset =
        on_first_huddl_read(
          fn ->
            Ash.Seed.update!(context.source, %{virtual_link: @rotated_link})
            Ash.Seed.update!(context.owner, %{confirmed_at: DateTime.utc_now()})
          end,
          fn -> copy_changeset(context.source.id, context.owner, %{}) end
        )

      refute changeset.attributes[:virtual_link] == @virtual_link
      assert {:copied_from_id, "could not be found"} in error_messages(changeset)
    end

    test "reads and authorizes the copy source in a single database query", context do
      organizer = generate(user(role: :user))

      generate(
        group_member(
          group_id: context.group.id,
          user_id: organizer.id,
          role: "organizer",
          actor: context.owner
        )
      )

      cover = cover_image(context.source)

      {{:ok, source}, queries} =
        record_queries(fn ->
          Communities.get_copy_source(context.source.id, actor: organizer)
        end)

      assert source.virtual_link == @virtual_link
      assert source.current_cover_image_id == cover.id
      assert [sql] = queries
      assert sql =~ ~s(FROM "huddlz")
      assert sql =~ ~s("confirmed_at")
      assert sql =~ ~s("group_members")
      # Only the online link's field policy asks who is going.
      assert sql =~ ~s("huddl_attendees")
    end
  end

  test "a cover that is gone by the time the copy is saved is left behind", context do
    cover = cover_image(context.source)

    assert {:ok, copy} =
             on_first_huddl_read(
               fn -> Huddlz.Repo.delete_all(where(HuddlCoverImage, id: ^cover.id)) end,
               fn ->
                 Communities.create_huddl(
                   %{copied_from_id: context.source.id, date: Date.add(eastern_today(), 12)},
                   actor: context.owner
                 )
               end
             )

    assert Communities.list_huddl_cover_images!(copy.id, authorize?: false) == []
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
    assert CopyFromHuddl.source_id(changeset) == context.source.id
  end

  test "an organizer of a private group can copy a draft and its online link" do
    owner = generate(user(role: :user))
    group = generate(group(owner_id: owner.id, is_public: false, actor: owner))
    organizer = generate(user(role: :user))

    generate(
      group_member(
        group_id: group.id,
        user_id: organizer.id,
        role: "organizer",
        actor: owner
      )
    )

    draft =
      generate(
        huddl(
          group_id: group.id,
          actor: owner,
          draft: true,
          event_type: :virtual,
          virtual_link: @virtual_link
        )
      )

    changeset = copy_changeset(draft.id, organizer, %{})

    assert changeset.attributes.virtual_link == @virtual_link
    assert changeset.attributes.title == draft.title
    assert changeset.attributes.group_id == group.id
  end

  defp cover_image(huddl) do
    Ash.Seed.seed!(HuddlCoverImage, %{
      filename: "banner.jpg",
      content_type: "image/jpeg",
      size_bytes: 1000,
      storage_path: "/uploads/huddl_cover_images/#{huddl.id}/banner.jpg",
      thumbnail_path: "/uploads/huddl_cover_images/#{huddl.id}/banner_thumb.jpg",
      huddl_id: huddl.id
    })
  end

  defp on_first_huddl_read(callback, fun) do
    test_pid = self()
    triggered = :atomics.new(1, [])
    handler_id = "copy-huddl-interleave-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:huddlz, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if self() == test_pid and
             is_binary(metadata[:query]) and
             metadata.query =~ ~s(FROM "huddlz") and
             :atomics.compare_exchange(triggered, 1, 0, 1) == :ok do
          callback.()
        end
      end,
      nil
    )

    try do
      fun.()
    after
      :telemetry.detach(handler_id)
    end
  end

  defp record_queries(fun) do
    test_pid = self()
    handler_id = "copy-huddl-queries-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:huddlz, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if self() == test_pid and is_binary(metadata[:query]) do
          send(test_pid, {:recorded_query, metadata.query})
        end
      end,
      nil
    )

    try do
      result = fun.()
      {result, drain_queries([])}
    after
      :telemetry.detach(handler_id)
    end
  end

  defp drain_queries(acc) do
    receive do
      {:recorded_query, sql} -> drain_queries([sql | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp assert_treated_as_missing(source, actor, input) do
    changeset = copy_changeset(source.id, actor, input)
    missing = copy_changeset(Ash.UUID.generate(), actor, input)

    assert comparable(changeset.attributes) == comparable(missing.attributes)
    assert changeset.context[:paper_trail_metadata] == missing.context[:paper_trail_metadata]
    assert error_messages(changeset) == error_messages(missing)
    assert {:copied_from_id, "could not be found"} in error_messages(changeset)
    assert is_nil(CopyFromHuddl.source_id(changeset))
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
