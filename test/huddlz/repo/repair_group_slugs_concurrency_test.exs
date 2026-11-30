defmodule Huddlz.Repo.RepairGroupSlugsConcurrencyTest do
  @moduledoc """
  The repair and an owner's own edit of the same group, on two connections:
  the edit is never overwritten.
  """
  use ExUnit.Case, async: false

  import Huddlz.Generator

  alias Ecto.Adapters.SQL.Sandbox
  alias Huddlz.Communities.Group.SlugRepair
  alias Huddlz.Repo

  test "an owner's edit that commits while the repair is waiting is kept" do
    Sandbox.unboxed_run(Repo, fn ->
      owner = generate(user(role: :user))
      group = generate(group(actor: owner))
      id = Ecto.UUID.dump!(group.id)
      on_exit(fn -> Sandbox.unboxed_run(Repo, fn -> delete_fixtures(owner, group) end) end)

      Repo.query!("UPDATE groups SET slug = 'Old Slug' WHERE id = $1", [id])
      parent = self()

      edit =
        Task.async(fn ->
          Sandbox.unboxed_run(Repo, fn ->
            Repo.transaction(fn ->
              Repo.query!("UPDATE groups SET slug = 'owners-choice' WHERE id = $1", [id])
              send(parent, :edited)

              receive do
                :commit -> :ok
              after
                5_000 -> flunk("Commit signal was not received")
              end
            end)
          end)
        end)

      assert_receive :edited, 5_000

      repair =
        Task.async(fn -> Sandbox.unboxed_run(Repo, fn -> Repo.query!(SlugRepair.sql()) end) end)

      # The repair waits for the edit instead of deciding on what it read before.
      refute Task.yield(repair, 500)
      send(edit.pid, :commit)
      assert {:ok, :ok} = Task.await(edit, 10_000)
      Task.await(repair, 10_000)

      assert %{rows: [["owners-choice"]]} =
               Repo.query!("SELECT slug FROM groups WHERE id = $1", [id])
    end)
  end

  defp delete_fixtures(owner, group) do
    Repo.query!("DELETE FROM oban_jobs WHERE args->>'user_id' = $1", [owner.id])
    Repo.query!("DELETE FROM groups WHERE id = $1", [Ecto.UUID.dump!(group.id)])
    Repo.query!("DELETE FROM users WHERE id = $1", [Ecto.UUID.dump!(owner.id)])
  end
end
