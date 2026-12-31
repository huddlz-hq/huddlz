defmodule Huddlz.Communities.GroupMemberConcurrencyTest do
  @moduledoc """
  A removal or a role change is decided on the membership and the roles as
  they stand once the group is locked. The other change may commit after the
  caller was authorized and before the caller's own write.
  """
  use ExUnit.Case, async: false

  import Ecto.Query
  import Huddlz.Generator

  alias Ecto.Adapters.SQL.Sandbox
  alias Huddlz.Accounts.AccessEvents
  alias Huddlz.{Audit, Communities, Repo}
  alias Huddlz.Communities.{GroupMember, MembershipEvents}

  require Ash.Query

  test "an organizer's removal that overlaps the member's promotion removes nobody" do
    Sandbox.unboxed_run(Repo, fn ->
      ctx = roster()
      as_loaded = membership(ctx.group, ctx.member)

      promotion =
        held_open(self(), :promoted, fn ->
          Communities.change_member_role!(as_loaded, :organizer, actor: ctx.owner)
        end)

      assert_receive :promoted, 5_000

      removal =
        on_its_own_connection(fn ->
          Communities.remove_member(as_loaded, ctx.group.id, ctx.member.id, actor: ctx.organizer)
        end)

      # Long enough for the removal to be authorized and reach the group's lock.
      refute Task.yield(removal, 500)
      send(promotion.pid, :commit)
      assert {:ok, _} = Task.await(promotion, 10_000)

      assert {:error, _} = Task.await(removal, 10_000)
      assert %GroupMember{role: :organizer} = membership(ctx.group, ctx.member)
    end)
  end

  test "a role change that overlaps the owner handing the group over changes nothing" do
    Sandbox.unboxed_run(Repo, fn ->
      ctx = roster()
      as_loaded = membership(ctx.group, ctx.member)

      handover =
        held_open(self(), :handed_over, fn ->
          Communities.transfer_group_ownership!(ctx.group, ctx.organizer.id, actor: ctx.owner)
        end)

      assert_receive :handed_over, 5_000

      change =
        on_its_own_connection(fn ->
          Communities.change_member_role(as_loaded, :organizer, actor: ctx.owner)
        end)

      refute Task.yield(change, 500)
      send(handover.pid, :commit)
      assert {:ok, _} = Task.await(handover, 10_000)

      assert {:error, _} = Task.await(change, 10_000)
      assert %GroupMember{role: :member} = membership(ctx.group, ctx.member)
    end)
  end

  test "a role asked for while another change lands is applied to the membership as it then stands" do
    Sandbox.unboxed_run(Repo, fn ->
      ctx = roster()
      as_loaded = membership(ctx.group, ctx.member)
      %{group: %{id: group_id}, member: %{id: member_id}} = ctx

      # What the member's own open pages and an open roster listen for.
      :ok = AccessEvents.subscribe(member_id)
      :ok = MembershipEvents.subscribe(group_id)

      promotion =
        held_open(self(), :promoted, fn ->
          Communities.change_member_role!(as_loaded, :organizer, actor: ctx.owner)
        end)

      assert_receive :promoted, 5_000
      refute_received {{:access_changed, _}, _}
      refute_received {:group_membership_changed, _}

      # Asked of a member, to stay a member: no change when it was asked. It
      # is held open as well, so each change's announcement can be told apart
      # from the other's: two senders are not ordered against each other.
      kept =
        held_open(self(), :kept, fn ->
          Communities.change_member_role(as_loaded, :member, actor: ctx.owner)
        end)

      wait_until_blocked_by(kept, promotion)

      # The promotion commits and is announced: the member's pages, then the roster.
      send(promotion.pid, :commit)
      assert {:ok, _} = Task.await(promotion, 10_000)

      assert announcements(2) == [
               {{:access_changed, group_id}, member_id},
               {:group_membership_changed, group_id}
             ]

      # The second request has now made its change, and says nothing until it commits.
      assert_receive :kept, 5_000
      assert announcements(1, 300) == []

      send(kept.pid, :commit)
      assert {:ok, {:ok, %GroupMember{role: :member}}} = Task.await(kept, 10_000)

      assert announcements(2) == [
               {{:access_changed, group_id}, member_id},
               {:group_membership_changed, group_id}
             ]

      assert %GroupMember{role: :member} = membership(ctx.group, ctx.member)

      assert [%{"previous_role" => "organizer", "new_role" => "member"} | _] =
               role_notices(ctx.member)
    end)
  end

  test "leaving while one's role is being changed never ends in a deadlock" do
    for _round <- 1..8 do
      Sandbox.unboxed_run(Repo, fn ->
        ctx = roster()
        as_loaded = membership(ctx.group, ctx.member)
        parent = self()

        tasks =
          for fun <- [
                fn -> Communities.leave_group(as_loaded, actor: ctx.member) end,
                fn -> Communities.change_member_role(as_loaded, :member, actor: ctx.owner) end
              ] do
            Task.async(fn ->
              Sandbox.unboxed_run(Repo, fn ->
                send(parent, {:ready, self()})

                receive do
                  :go -> fun.()
                after
                  5_000 -> flunk("Start signal was not received")
                end
              end)
            end)
          end

        for task <- tasks do
          pid = task.pid
          assert_receive {:ready, ^pid}, 5_000
        end

        Enum.each(tasks, &send(&1.pid, :go))
        results = Task.await_many(tasks, 10_000)

        refute Enum.any?(results, &(inspect(&1) =~ "deadlock"))
        assert is_nil(membership(ctx.group, ctx.member))
      end)
    end
  end

  test "leaving does not wait behind a change that holds the group" do
    Sandbox.unboxed_run(Repo, fn ->
      ctx = roster()
      organizer_row = membership(ctx.group, ctx.organizer)
      member_row = membership(ctx.group, ctx.member)

      # A removal elsewhere in the roster holds the group's row until it commits.
      removal =
        held_open(self(), :removed, fn ->
          Communities.remove_member!(organizer_row, ctx.group.id, ctx.organizer.id,
            actor: ctx.owner
          )
        end)

      assert_receive :removed, 5_000

      leave =
        on_its_own_connection(fn -> Communities.leave_group(member_row, actor: ctx.member) end)

      assert {:ok, :ok} = Task.yield(leave, 2_000)
      send(removal.pid, :commit)
      assert {:ok, _} = Task.await(removal, 10_000)
      assert is_nil(membership(ctx.group, ctx.member))
    end)
  end

  defp announcements(count, wait \\ 2_000)
  defp announcements(0, _wait), do: []

  defp announcements(count, wait) do
    receive do
      {{:access_changed, _group_id}, _user_id} = announcement ->
        [announcement | announcements(count - 1, wait)]

      {:group_membership_changed, _group_id} = announcement ->
        [announcement | announcements(count - 1, wait)]
    after
      wait -> []
    end
  end

  # The database itself says who is waiting for whom.
  defp wait_until_blocked_by(waiter, blocker, attempts \\ 100)
  defp wait_until_blocked_by(_waiter, _blocker, 0), do: flunk("The wait never began")

  defp wait_until_blocked_by(waiter, blocker, attempts) do
    %{rows: [[blockers]]} =
      Repo.query!("SELECT pg_blocking_pids($1)", [backend(waiter)])

    if backend(blocker) in blockers do
      :ok
    else
      Process.sleep(50)
      wait_until_blocked_by(waiter, blocker, attempts - 1)
    end
  end

  # The database connection a task is working on, which it reports as it starts.
  defp backend(%Task{pid: pid}) do
    case Process.get({:backend, pid}) do
      nil ->
        assert_receive {:backend, ^pid, backend}, 5_000
        Process.put({:backend, pid}, backend)
        backend

      backend ->
        backend
    end
  end

  # Newest first.
  defp role_notices(user) do
    uuid = Ecto.UUID.dump!(user.id)

    Repo.query!(
      "SELECT payload FROM notifications WHERE user_id = $1 AND trigger = 'group_role_changed' ORDER BY inserted_at DESC",
      [uuid]
    ).rows
    |> Enum.map(fn [payload] -> payload end)
  end

  defp roster do
    owner = generate(user(role: :user))
    organizer = generate(user(role: :user))
    member = generate(user(role: :user))
    cleanup_on_exit([owner, organizer, member])

    {group, _memberships} =
      generate_group_with_members(
        owner: owner,
        group: [is_public: true],
        members: [%{user: organizer, role: :organizer}, %{user: member, role: :member}]
      )

    %{owner: owner, organizer: organizer, member: member, group: group}
  end

  defp membership(group, user) do
    GroupMember
    |> Ash.Query.for_read(:read_roster, %{}, authorize?: false)
    |> Ash.Query.filter(group_id == ^group.id and user_id == ^user.id)
    |> Ash.read_one!()
  end

  defp on_its_own_connection(fun) do
    parent = self()

    Task.async(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()")
        send(parent, {:backend, self(), backend})
        fun.()
      end)
    end)
  end

  # Runs `fun` on its own connection inside a transaction that stays open
  # until the task is told to commit. The transaction is Ash's, as every
  # caller's is: a change is announced once the transaction that holds it
  # commits, and Ash cannot see a bare repo transaction commit.
  defp held_open(parent, done, fun) do
    on_its_own_connection(fn ->
      Ash.transact(GroupMember, fn ->
        result = fun.()
        send(parent, done)

        receive do
          :commit -> result
        after
          5_000 -> flunk("Commit signal was not received")
        end
      end)
    end)
  end

  defp cleanup_on_exit(users) do
    ids = Enum.map(users, & &1.id)
    on_exit(fn -> Sandbox.unboxed_run(Repo, fn -> delete_fixtures(ids) end) end)
  end

  defp delete_fixtures(ids) do
    for resource <- Audit.version_resources() do
      Repo.delete_all(from version in resource, where: version.actor_id in ^ids)
    end

    Repo.query!(
      "DELETE FROM oban_jobs WHERE args->>'user_id' = ANY($1) OR args->'user_ids' ?| $1",
      [ids]
    )

    uuids = Enum.map(ids, &Ecto.UUID.dump!/1)
    Repo.query!("DELETE FROM groups WHERE owner_id = ANY($1::uuid[])", [uuids])
    Repo.query!("DELETE FROM users WHERE id = ANY($1::uuid[])", [uuids])
  end
end
