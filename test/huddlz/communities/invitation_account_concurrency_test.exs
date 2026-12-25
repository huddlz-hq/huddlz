defmodule Huddlz.Communities.InvitationAccountConcurrencyTest do
  use ExUnit.Case, async: false

  import Huddlz.Generator
  alias Ecto.Adapters.SQL.Sandbox
  alias Huddlz.{Accounts, Communities, Notifications, Repo}
  alias Huddlz.Accounts.EmailChange
  alias Huddlz.Communities.GroupInvitation.{ConfirmedRecipientWorker, EmailToken, EmailWorker}

  setup context do
    Sandbox.unboxed_run(Repo, fn ->
      owner = generate(user())
      group = generate(group(actor: owner, is_public: false))
      address = "account-lock-#{Ecto.UUID.generate()}@example.com"

      invite =
        Communities.invite_to_group_by_email!(
          group.id,
          address,
          Map.get(context, :invitation_role, :member),
          actor: owner
        )

      user =
        generate(user_with_password(email: address))
        |> Ash.Seed.update!(%{confirmed_at: DateTime.utc_now()})

      ids = Enum.map([owner, user], &Ecto.UUID.dump!(&1.id))

      on_exit(fn ->
        Sandbox.unboxed_run(Repo, fn ->
          Repo.query!(
            "DELETE FROM oban_jobs WHERE args->>'invitation_id' = $1 OR args->>'user_id' IN ($2, $3) OR args->'user_ids' ?| ARRAY[$2, $3] OR args->>'old_email' = $4 OR args->>'invitation_id' IN (SELECT id::text FROM group_invitations WHERE inviter_id = $5)",
            [invite.id, owner.id, user.id, address, Ecto.UUID.dump!(owner.id)]
          )

          Repo.query!("DELETE FROM groups WHERE owner_id = $1", [Ecto.UUID.dump!(owner.id)])
          Repo.query!("DELETE FROM users WHERE id = ANY($1::uuid[])", [ids])
        end)
      end)

      %{owner: owner, group: group, invitation: invite, user: user}
    end)
  end

  test "deletion can finish while the confirmation worker waits on the account", ctx do
    Sandbox.unboxed_run(Repo, fn ->
      job = %Oban.Job{args: %{"user_id" => ctx.user.id, "email" => to_string(ctx.user.email)}}

      overlap(ctx, fn -> ConfirmedRecipientWorker.perform(job) end, fn ->
        assert {:ok, _} = Accounts.delete_account(ctx.user, "Password123!", actor: ctx.user)
      end)

      assert :ok = ConfirmedRecipientWorker.perform(job)

      assert [] ==
               Repo.query!("SELECT id FROM group_invitations WHERE id = $1", [
                 Ecto.UUID.dump!(ctx.invitation.id)
               ]).rows
    end)
  end

  test "opening a link waits for the account and rechecks the approved address", ctx do
    Sandbox.unboxed_run(Repo, fn ->
      approve = pending_change(ctx.user)
      token = EmailToken.sign(ctx.invitation)

      assert {:error, _} =
               overlap(
                 ctx,
                 fn -> Communities.open_email_group_invitation(token, actor: ctx.user) end,
                 approve
               )

      assert is_nil(
               Communities.get_group_invitation!(ctx.invitation.id, authorize?: false).invitee_id
             )
    end)
  end

  test "inviting by email waits for the account and resolves the address after approval", ctx do
    Sandbox.unboxed_run(Repo, fn ->
      other = generate(group(actor: ctx.owner, is_public: false))
      approve = pending_change(ctx.user)

      assert {:ok, %{invitee_id: nil}} =
               overlap(
                 %{ctx | group: other},
                 fn ->
                   Communities.invite_to_group_by_email(other.id, ctx.user.email, :member,
                     actor: ctx.owner
                   )
                 end,
                 approve
               )
    end)
  end

  test "deletion can finish while an email invitation waits for its recipient's account", ctx do
    Sandbox.unboxed_run(Repo, fn ->
      other = generate(group(actor: ctx.owner, is_public: false))

      assert {:error, error} =
               overlap(
                 %{ctx | group: other},
                 fn ->
                   Communities.invite_to_group_by_email(other.id, ctx.user.email, :member,
                     actor: ctx.owner
                   )
                 end,
                 fn ->
                   assert {:ok, _} =
                            Accounts.delete_account(ctx.user, "Password123!", actor: ctx.user)
                 end
               )

      assert Exception.message(error) =~ "Account unavailable"
      assert [] = Communities.list_group_invitations!(other.id, actor: ctx.owner)
    end)
  end

  test "both workers on separate connections deliver one inbox entry and one account email",
       ctx do
    Sandbox.unboxed_run(Repo, fn ->
      address = to_string(ctx.user.email)
      id = ctx.invitation.id
      run_overlapping_workers(ctx)

      assert [%{payload: %{"invitation_id" => ^id}}] =
               Notifications.list_for_user!(actor: ctx.user)

      assert %{failure: 0} = Oban.drain_queue(queue: :notifications, with_safety: false)
      assert_received {:email, %Swoosh.Email{subject: "Invitation to " <> _, to: [{_, ^address}]}}
      refute_received {:email, %Swoosh.Email{subject: "Invitation to " <> _, to: [{_, ^address}]}}
    end)
  end

  @tag invitation_role: :organizer
  test "overlapping workers announce an upgraded offer once on the bound invitation",
       ctx do
    Sandbox.unboxed_run(Repo, fn ->
      address = to_string(ctx.user.email)
      bound = invite_at_previous_address(ctx, :member)

      before = deadlocks()
      run_overlapping_workers(ctx)
      assert deadlocks() == before

      recipient_id = ctx.user.id

      assert %{status: :superseded, invitee_id: ^recipient_id} =
               Communities.get_group_invitation!(ctx.invitation.id, actor: ctx.owner)

      assert [%{id: id, status: :pending, role: :organizer}] =
               Communities.group_invitations_for_actor!(actor: ctx.user)

      assert id == bound.id

      notices = Notifications.list_for_user!(actor: ctx.user)
      assert Enum.map(notices, & &1.payload["invitation_id"]) == [id, id]
      assert Enum.sort(Enum.map(notices, & &1.payload["role"])) == ["member", "organizer"]

      assert %{failure: 0} = Oban.drain_queue(queue: :notifications, with_safety: false)
      assert_received {:email, %Swoosh.Email{subject: "Invitation to " <> _, to: [{_, ^address}]}}
      refute_received {:email, %Swoosh.Email{subject: "Invitation to " <> _, to: [{_, ^address}]}}
    end)
  end

  test "opening a link while delivery combines its offer returns the recipient’s combined invitation",
       ctx do
    Sandbox.unboxed_run(Repo, fn ->
      invite_at_previous_address(ctx, :organizer)
      token = EmailToken.sign(ctx.invitation)
      before = deadlocks()

      {:ok, waiter} =
        Repo.transact(fn ->
          assert :ok = ConfirmedRecipientWorker.deliver(ctx.invitation, ctx.user)

          waiter =
            wait_for_blocked(fn ->
              Communities.open_email_group_invitation(token, actor: ctx.user)
            end)

          {:ok, waiter}
        end)

      assert {:ok, %{status: :superseded}} = Task.await(waiter, 10_000)
      assert {:error, _} = Communities.open_email_group_invitation(token, actor: ctx.owner)
      assert deadlocks() == before
    end)
  end

  test "delivery waits for acceptance and quietly retires the second member offer", ctx do
    Sandbox.unboxed_run(Repo, fn ->
      first = invite_at_previous_address(ctx, :member)
      before = deadlocks()

      {:ok, waiter} =
        Repo.transact(fn ->
          Communities.accept_group_invitation!(first, actor: ctx.user)

          waiter =
            wait_for_blocked(fn -> ConfirmedRecipientWorker.deliver(ctx.invitation, ctx.user) end)

          {:ok, waiter}
        end)

      assert :ok = Task.await(waiter, 10_000)
      assert :ok = EmailWorker.perform(%Oban.Job{args: %{"invitation_id" => ctx.invitation.id}})

      user_id = ctx.user.id

      assert %{status: :already_member, invitee_id: ^user_id, announced_at: nil} =
               Communities.get_group_invitation!(ctx.invitation.id, actor: ctx.owner)

      assert [original] = Notifications.list_for_user!(actor: ctx.user)
      assert original.payload["invitation_id"] == first.id
      assert deadlocks() == before
    end)
  end

  defp invite_at_previous_address(ctx, role) do
    old = Ash.Seed.update!(ctx.user, %{email: "old-#{ctx.user.id}@example.com"})
    invitation = Communities.invite_to_group!(ctx.group.id, old.id, role, actor: ctx.owner)
    Ash.Seed.update!(old, %{email: ctx.user.email})
    invitation
  end

  defp run_overlapping_workers(ctx) do
    {:ok, waiter} =
      Repo.transact(fn ->
        assert :ok = EmailWorker.perform(%Oban.Job{args: %{"invitation_id" => ctx.invitation.id}})

        waiter =
          wait_for_blocked(fn ->
            ConfirmedRecipientWorker.perform(%Oban.Job{
              args: %{"user_id" => ctx.user.id, "email" => to_string(ctx.user.email)}
            })
          end)

        {:ok, waiter}
      end)

    assert :ok = Task.await(waiter, 10_000)
  end

  defp deadlocks do
    Repo.query!("SELECT pg_stat_clear_snapshot()")

    %{rows: [[count]]} =
      Repo.query!("SELECT deadlocks FROM pg_stat_database WHERE datname = current_database()")

    count
  end

  defp pending_change(user) do
    replacement = "changed-#{user.id}@example.com"
    assert {:ok, _} = Accounts.change_email(user, replacement, "Password123!", actor: user)

    approve = fn address ->
      %{rows: [[token]]} =
        Repo.query!(
          "SELECT args->>'token' FROM oban_jobs WHERE args->>'to' = $1 AND args ? 'new_email'",
          [address]
        )

      assert {:ok, _} = EmailChange.approve(token)
    end

    approve.(to_string(user.email))
    fn -> approve.(replacement) end
  end

  defp overlap(ctx, invitation_action, account_action) do
    {:ok, waiter} =
      Repo.transact(fn ->
        Repo.query!("SELECT id FROM users WHERE id = $1 FOR UPDATE", [
          Ecto.UUID.dump!(ctx.user.id)
        ])

        waiter = wait_for_blocked(invitation_action)

        # These succeed immediately only if the waiter took the account first.
        Repo.query!("SELECT id FROM groups WHERE id = $1 FOR UPDATE NOWAIT", [
          Ecto.UUID.dump!(ctx.group.id)
        ])

        Repo.query!("SELECT id FROM group_invitations WHERE id = $1 FOR UPDATE NOWAIT", [
          Ecto.UUID.dump!(ctx.invitation.id)
        ])

        account_action.()
        {:ok, waiter}
      end)

    Task.await(waiter, 10_000)
  end

  defp wait_for_blocked(action) do
    waiter = start_waiter(self(), action)
    assert_receive {:backend, pid}, 5_000
    await_lock_wait(pid, System.monotonic_time(:millisecond) + 5_000)
    waiter
  end

  defp start_waiter(parent, invitation_action) do
    Task.async(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        %{rows: [[pid]]} = Repo.query!("SELECT pg_backend_pid()")
        send(parent, {:backend, pid})
        invitation_action.()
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
