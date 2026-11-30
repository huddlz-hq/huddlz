defmodule Huddlz.Communities.Huddl.CopyCoverConcurrencyTest do
  use ExUnit.Case, async: false

  import Ecto.Query
  import Huddlz.Generator

  alias Ecto.Adapters.SQL.Sandbox
  alias Huddlz.{Audit, Communities, Repo, Storage}
  alias Huddlz.Communities.HuddlCoverImage

  @original "test/fixtures/test_image.jpg"
  @replacement "test/fixtures/tall_red_blue.png"

  setup do
    Mox.stub_with(Huddlz.MockStorage, Huddlz.Storage.Local)
    :ok
  end

  test "a copy takes the cover it was allowed, not one that replaced it before the copy was saved" do
    # Committed fixtures let the role and the cover change on a connection of
    # their own, between the copy being authorized and it locking the group.
    # A shared sandbox connection could not commit in between.
    Sandbox.unboxed_run(Repo, fn ->
      owner = generate(user(role: :user))
      organizer = generate(user(role: :user))
      cleanup_on_exit([owner, organizer])

      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))

      membership =
        generate(
          group_member(group_id: group.id, user_id: organizer.id, role: "organizer", actor: owner)
        )

      source =
        generate(
          huddl(
            group_id: group.id,
            actor: owner,
            event_type: :virtual,
            virtual_link: "https://meet.example.com/pairing"
          )
        )

      original = cover(source, @original, "original.jpg")

      result =
        once_authorized(
          fn ->
            on_another_connection(fn ->
              Communities.change_member_role!(membership, :member, actor: owner)
              Ash.Seed.update!(original, %{deleted_at: DateTime.utc_now()})
              cover(source, @replacement, "replacement.png")
            end)
          end,
          fn ->
            Communities.create_huddl(
              %{copied_from_id: source.id, date: Date.add(eastern_today(), 12)},
              actor: organizer
            )
          end
        )

      assert %{role: :member} = Ash.reload!(membership, authorize?: false)
      assert current_cover(source.id) == File.read!(@replacement)

      assert {:ok, copy} = result
      assert current_cover(copy.id) == File.read!(@original)
    end)
  end

  # Runs `change` once, right as `fun` opens its transaction: after the create
  # has been authorized and before it locks the group.
  defp once_authorized(change, fun) do
    test_pid = self()
    pending = :atomics.new(1, [])
    handler = "copy-cover-interleave-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler,
      [:huddlz, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if self() == test_pid and metadata[:query] == "begin" and
             :atomics.compare_exchange(pending, 1, 0, 1) == :ok do
          change.()
        end
      end,
      nil
    )

    try do
      fun.()
    after
      :telemetry.detach(handler)
    end
  end

  defp on_another_connection(fun) do
    fn -> Sandbox.unboxed_run(Repo, fun) end
    |> Task.async()
    |> Task.await(10_000)
  end

  defp cover(huddl, file, name) do
    storage_path = "/uploads/huddl_cover_images/#{huddl.id}/#{name}"
    thumbnail_path = "/uploads/huddl_cover_images/#{huddl.id}/thumb_#{name}"

    {:ok, _} = Storage.Local.put(file, storage_path, "image/jpeg")
    {:ok, _} = Storage.Local.put(file, thumbnail_path, "image/jpeg")

    Ash.Seed.seed!(HuddlCoverImage, %{
      filename: name,
      content_type: "image/jpeg",
      size_bytes: File.stat!(file).size,
      storage_path: storage_path,
      thumbnail_path: thumbnail_path,
      huddl_id: huddl.id
    })
  end

  defp current_cover(huddl_id) do
    [image | _older] = Communities.list_huddl_cover_images!(huddl_id, authorize?: false)
    File.read!(Path.join("priv/static", image.storage_path))
  end

  defp cleanup_on_exit(users) do
    ids = Enum.map(users, & &1.id)
    %{rows: [[last_job]]} = Repo.query!("SELECT coalesce(max(id), 0) FROM oban_jobs")

    on_exit(fn -> Sandbox.unboxed_run(Repo, fn -> delete_fixtures(ids, last_job) end) end)
  end

  defp delete_fixtures(ids, last_job) do
    uuids = Enum.map(ids, &Ecto.UUID.dump!/1)

    %{rows: huddlz} =
      Repo.query!(
        "SELECT h.id FROM huddlz h JOIN groups g ON g.id = h.group_id WHERE g.owner_id = ANY($1::uuid[])",
        [uuids]
      )

    for [id] <- huddlz do
      File.rm_rf!("priv/static/uploads/huddl_cover_images/#{Ecto.UUID.load!(id)}")
    end

    for resource <- Audit.version_resources() do
      Repo.delete_all(from version in resource, where: version.actor_id in ^ids)
    end

    # Nothing else runs beside a synchronous test, so every later job is its own.
    Repo.query!("DELETE FROM oban_jobs WHERE id > $1", [last_job])
    Repo.query!("DELETE FROM groups WHERE owner_id = ANY($1::uuid[])", [uuids])
    Repo.query!("DELETE FROM users WHERE id = ANY($1::uuid[])", [uuids])
  end
end
