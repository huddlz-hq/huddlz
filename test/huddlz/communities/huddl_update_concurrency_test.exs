defmodule Huddlz.Communities.HuddlUpdateConcurrencyTest do
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]
  import Huddlz.Generator
  import Huddlz.Test.Helpers.Overlap
  import Huddlz.Test.Helpers.RulesCheck

  alias Ecto.Adapters.SQL.Sandbox
  alias Huddlz.{Accounts, Communities, Repo}
  alias Huddlz.Communities.{GroupMember, HuddlUpdate}

  setup do
    Sandbox.unboxed_run(Repo, fn ->
      [owner, admin, organizer] =
        people = [generate(user()), generate(user(role: :admin)), generate(user())]

      group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
      huddl = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))

      membership =
        generate(
          group_member(group_id: group.id, user_id: organizer.id, role: :organizer, actor: owner)
        )

      on_exit(fn -> clean_up(people, group) end)

      %{
        admin: admin,
        organizer: agreed(organizer),
        membership: membership,
        huddl: huddl
      }
    end)
  end

  test "an organizer who's leaving the group can't send an update any more", ctx do
    check_says("fine")

    Sandbox.unboxed_run(Repo, fn ->
      assert {:error, %Ash.Error.Forbidden{}} =
               overlap(
                 fn ->
                   assert :ok = Communities.leave_group(ctx.membership, actor: ctx.organizer)
                 end,
                 fn ->
                   Communities.send_huddl_update(ctx.huddl.id, "See you there",
                     actor: ctx.organizer
                   )
                 end
               )

      assert updates(ctx) == []
    end)
  end

  test "an organizer who's being suspended can't remove an update any more", ctx do
    Sandbox.unboxed_run(Repo, fn ->
      update =
        Ash.Seed.seed!(HuddlUpdate, %{
          huddl_id: ctx.huddl.id,
          author_id: ctx.organizer.id,
          body: "See you there"
        })

      assert {:error, %Ash.Error.Invalid{}} =
               overlap(
                 fn ->
                   assert {:ok, _} =
                            Accounts.suspend_user(ctx.organizer, "Spam", actor: ctx.admin)
                 end,
                 fn -> Communities.remove_huddl_update(update, actor: ctx.organizer) end
               )

      assert [_update] = updates(ctx)
    end)
  end

  defp updates(ctx),
    do: Repo.all(from u in HuddlUpdate, where: u.huddl_id == ^ctx.huddl.id, select: u.id)

  defp clean_up(people, group) do
    Sandbox.unboxed_run(Repo, fn ->
      ids = Enum.map(people, & &1.id)

      Repo.query!(
        "DELETE FROM oban_jobs WHERE args->>'user_id' = ANY($1) OR args->'user_ids' ?| $1",
        [ids]
      )

      Repo.query!("DELETE FROM groups WHERE id = $1", [Ecto.UUID.dump!(group.id)])

      for version <- [HuddlUpdate.Version, GroupMember.Version],
          do: Repo.delete_all(from v in version, where: v.actor_id in ^ids)

      Repo.query!("DELETE FROM users WHERE id = ANY($1::uuid[])", [
        Enum.map(ids, &Ecto.UUID.dump!/1)
      ])
    end)
  end
end
