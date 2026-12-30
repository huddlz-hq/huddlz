defmodule Huddlz.Accounts.AccountReportConcurrencyTest do
  use ExUnit.Case, async: false

  import Huddlz.Generator
  import Huddlz.Test.Helpers.RulesCheck

  alias Ecto.Adapters.SQL.Sandbox
  alias Huddlz.Accounts.AccountReport
  alias Huddlz.{Accounts, Communities, Repo}
  alias Huddlz.RulesCheck.NotSent

  setup do
    Sandbox.unboxed_run(Repo, fn ->
      reporter = generate(user())

      reported =
        Ash.Seed.update!(generate(user_with_password(password: "Password123!")), %{
          confirmed_at: DateTime.utc_now()
        })

      admin = generate(user(role: :admin))
      ids = Enum.map([reporter, reported, admin], &Ecto.UUID.dump!(&1.id))

      on_exit(fn ->
        Sandbox.unboxed_run(Repo, fn ->
          Repo.query!(
            "DELETE FROM oban_jobs WHERE args->>'user_id' = ANY($1) OR args->'user_ids' ?| $1",
            [[reporter.id, reported.id]]
          )

          Repo.query!("DELETE FROM groups WHERE owner_id = $1", [Ecto.UUID.dump!(reported.id)])
          Repo.query!("DELETE FROM users WHERE id = ANY($1::uuid[])", [ids])
        end)
      end)

      # Someone who has scheduled a public huddl can be reported by anyone.
      group = generate(group(owner_id: reported.id, is_public: true, actor: reported))
      huddl = generate(huddl(group_id: group.id, creator_id: reported.id, actor: reported))

      %{reporter: reporter, reported: reported, admin: admin, huddl: huddl}
    end)
  end

  test "deleting an account waits for a report on its way and holds the inbox", ctx do
    Sandbox.unboxed_run(Repo, fn ->
      assert {:ok, _} = overlap(fn -> assert {:ok, _} = report(ctx) end, fn -> delete(ctx) end)
      assert Accounts.get_user!(ctx.reported.id, authorize?: false).held_inbox
    end)
  end

  test "a report that comes after the deletion is refused", ctx do
    Sandbox.unboxed_run(Repo, fn ->
      assert {:error, error} =
               overlap(fn -> assert {:ok, _} = delete(ctx) end, fn -> report(ctx) end)

      assert Exception.message(error) =~ "Account unavailable"
    end)
  end

  test "deleting an account waits for its words to be known as being read", ctx do
    Sandbox.unboxed_run(Repo, fn ->
      assert {:ok, _} = overlap(fn -> assert {:ok, _} = read(ctx) end, fn -> delete(ctx) end)
      assert Accounts.get_user!(ctx.reported.id, authorize?: false).held_inbox
    end)
  end

  test "nothing by the account is read once it's being deleted", ctx do
    Sandbox.unboxed_run(Repo, fn ->
      assert {:error, error} =
               overlap(fn -> assert {:ok, _} = delete(ctx) end, fn -> read(ctx) end)

      assert Exception.message(error) =~ "Account unavailable"
    end)
  end

  test "held words can't go out while staff are reopening their report", ctx do
    check_says("fine")

    Sandbox.unboxed_run(Repo, fn ->
      agreed(ctx.reported)

      report =
        Ash.Seed.seed!(AccountReport, %{
          reported_user_id: ctx.reported.id,
          held_words: "See you there",
          held_as: "a threat",
          source_type: :huddl,
          source_id: ctx.huddl.id,
          handled_at: DateTime.utc_now(),
          expires_at: DateTime.add(DateTime.utc_now(), 30, :day)
        })

      assert {:error, %{errors: [%NotSent{reason: :held}]}} =
               overlap(
                 fn -> assert {:ok, _} = Accounts.reopen_report(report, actor: ctx.admin) end,
                 fn ->
                   Communities.send_huddl_update(ctx.huddl.id, "See you there",
                     actor: ctx.reported
                   )
                 end
               )
    end)
  end

  defp read(ctx), do: Accounts.start_reading(ctx.reported.id, "words", authorize?: false)

  defp report(ctx) do
    Accounts.report_account(%{reported_user_id: ctx.reported.id, reason: :spam},
      actor: ctx.reporter
    )
  end

  defp delete(ctx),
    do: Accounts.delete_account(ctx.reported, "Password123!", actor: ctx.reported)

  # Runs `first`, starts `second` on another connection, and commits `first`
  # only once `second` is waiting for it.
  defp overlap(first, second) do
    {:ok, waiter} =
      Repo.transact(fn ->
        first.()
        waiter = start_waiter(self(), second)
        assert_receive {:backend, pid}, 5_000
        await_lock_wait(pid, System.monotonic_time(:millisecond) + 5_000)
        {:ok, waiter}
      end)

    Task.await(waiter, 10_000)
  end

  defp start_waiter(parent, action) do
    Task.async(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        %{rows: [[pid]]} = Repo.query!("SELECT pg_backend_pid()")
        send(parent, {:backend, pid})
        action.()
      end)
    end)
  end

  defp await_lock_wait(pid, deadline) do
    %{rows: [[waiting]]} =
      Repo.query!("SELECT pg_backend_pid() = ANY(pg_blocking_pids($1))", [pid])

    unless waiting do
      assert System.monotonic_time(:millisecond) < deadline,
             "the expected PostgreSQL lock wait did not begin"

      await_lock_wait(pid, deadline)
    end
  end
end
