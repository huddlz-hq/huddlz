defmodule Huddlz.Repo.RepairGroupSlugsConcurrencyTest do
  @moduledoc """
  The repair and an owner's own edit of the same group, on two connections:
  neither waits on something the other holds, the edit is never overwritten,
  and writes to other groups go ahead while the repair waits.
  """
  use ExUnit.Case, async: false

  import Ecto.Query
  import Huddlz.Generator

  alias Ecto.Adapters.SQL.Sandbox
  alias Huddlz.{Audit, Repo}
  alias Huddlz.Communities.Group.SlugRepair

  test "an owner who has locked their group to edit it keeps their edit" do
    Sandbox.unboxed_run(Repo, fn ->
      owner = generate(user(role: :user))
      cleanup_on_exit(owner)
      group = generate(group(actor: owner))
      other = generate(group(actor: owner))
      id = Ecto.UUID.dump!(group.id)

      Repo.query!("UPDATE groups SET slug = 'Old Slug' WHERE id = $1", [id])
      parent = self()

      # The edit as the app makes it: a locking read first, the write after.
      edit =
        Task.async(fn ->
          Sandbox.unboxed_run(Repo, fn ->
            Repo.transaction(fn ->
              Repo.query!("SELECT id FROM groups WHERE id = $1 FOR NO KEY UPDATE", [id])
              send(parent, :locked)

              receive do
                :write -> :ok
              after
                5_000 -> flunk("Write signal was not received")
              end

              Repo.query!("UPDATE groups SET slug = 'owners-choice' WHERE id = $1", [id])
            end)
          end)
        end)

      assert_receive :locked, 5_000
      repair = Task.async(fn -> Sandbox.unboxed_run(Repo, fn -> SlugRepair.run(Repo) end) end)

      # The repair waits for the owner's row and holds up nobody else.
      refute Task.yield(repair, 500)

      assert %{num_rows: 1} =
               Repo.query!("UPDATE groups SET description = 'still writable' WHERE id = $1", [
                 Ecto.UUID.dump!(other.id)
               ])

      send(edit.pid, :write)
      assert {:ok, _} = Task.await(edit, 10_000)
      assert :ok = Task.await(repair, 10_000)

      assert %{rows: [["owners-choice"]]} =
               Repo.query!("SELECT slug FROM groups WHERE id = $1", [id])
    end)
  end

  defp cleanup_on_exit(owner) do
    on_exit(fn -> Sandbox.unboxed_run(Repo, fn -> delete_fixtures([owner.id]) end) end)
  end

  defp delete_fixtures(ids) do
    for resource <- Audit.version_resources() do
      Repo.delete_all(from version in resource, where: version.actor_id in ^ids)
    end

    Repo.query!("DELETE FROM oban_jobs WHERE args->>'user_id' = ANY($1)", [ids])
    uuids = Enum.map(ids, &Ecto.UUID.dump!/1)
    Repo.query!("DELETE FROM groups WHERE owner_id = ANY($1::uuid[])", [uuids])
    Repo.query!("DELETE FROM users WHERE id = ANY($1::uuid[])", [uuids])
  end
end
