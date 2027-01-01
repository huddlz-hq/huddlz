defmodule Huddlz.Communities.HuddlRsvpConcurrencyTest do
  use ExUnit.Case, async: false

  import Ecto.Query
  import Huddlz.Generator

  alias Ecto.Adapters.SQL.Sandbox
  alias Huddlz.{Accounts, Audit, Communities, Notifications, Repo}
  alias Huddlz.Communities.Huddl.RecurrenceHelper

  @password "Password123!"

  # A deadlock does not always reach the caller: the loser can be a write made
  # after the action committed. Count them where they happen, on any connection.
  setup do
    before_count = database_deadlocks()
    deadlocks = :counters.new(1, [])
    handler = {__MODULE__, make_ref()}
    :telemetry.attach(handler, [:huddlz, :repo, :query], &__MODULE__.count_deadlock/4, deadlocks)

    on_exit(fn ->
      :telemetry.detach(handler)
      assert database_deadlocks() == before_count
      assert :counters.get(deadlocks, 1) == 0, "PostgreSQL reported a deadlock during this test"
    end)
  end

  defp database_deadlocks do
    Sandbox.unboxed_run(Repo, fn ->
      %{rows: [[count]]} =
        Repo.query!("SELECT deadlocks FROM pg_stat_database WHERE datname = current_database()")

      count
    end)
  end

  @doc false
  def count_deadlock(_event, _measurements, %{result: {:error, error}}, deadlocks) do
    if match?(%Postgrex.Error{postgres: %{code: :deadlock_detected}}, error),
      do: :counters.add(deadlocks, 1, 1)
  end

  def count_deadlock(_event, _measurements, _metadata, _deadlocks), do: :ok

  for private? <- [false, true] do
    @private private?
    test "concurrent RSVPs cannot overbook a #{if private?, do: "members-only", else: "public"} huddl" do
      # Committed fixtures let each contender use a separate database connection.
      # Sharing a sandbox connection would serialize queries before row locking.
      Sandbox.unboxed_run(Repo, fn ->
        owner = generate(user(role: :user))
        members = Enum.map(1..2, fn _ -> generate(user(role: :user)) end)
        cleanup_on_exit([owner | members])

        {group, _memberships} =
          generate_group_with_members(
            owner: owner,
            group: [is_public: true],
            members: Enum.map(members, &%{user: &1, role: :member})
          )

        huddl =
          generate(
            huddl(
              group_id: group.id,
              creator_id: owner.id,
              actor: owner,
              event_type: :virtual,
              virtual_link: "https://example.com/meeting",
              is_private: @private,
              max_attendees: 2
            )
          )

        assert Ash.load!(huddl, :rsvp_count, authorize?: false).rsvp_count == 1

        parent = self()

        tasks =
          Enum.map(members, fn member ->
            Task.async(fn ->
              Sandbox.unboxed_run(Repo, fn ->
                %{rows: [[connection_id]]} = Repo.query!("SELECT pg_backend_pid()")
                send(parent, {:ready, self(), connection_id})

                receive do
                  :rsvp -> Communities.rsvp_huddl(huddl, actor: member)
                after
                  5_000 -> flunk("RSVP start signal was not received")
                end
              end)
            end)
          end)

        connection_ids =
          Enum.map(tasks, fn task ->
            pid = task.pid
            assert_receive {:ready, ^pid, connection_id}, 5_000
            connection_id
          end)

        assert length(Enum.uniq(connection_ids)) == 2
        Enum.each(tasks, &send(&1.pid, :rsvp))
        results = Task.await_many(tasks, 10_000)

        assert Enum.count(results, &match?({:ok, _}, &1)) == 1
        assert [{:error, error}] = Enum.filter(results, &match?({:error, _}, &1))
        assert Exception.message(error) =~ "This huddl is full"
        assert Ash.load!(huddl, :rsvp_count, authorize?: false).rsvp_count == 2
      end)
    end
  end

  describe "account release" do
    setup do
      Sandbox.unboxed_run(Repo, fn ->
        owner = generate(user())
        leaving = generate(user())
        waiting = generate(user())
        admin = generate(user(role: :admin))
        cleanup_on_exit([owner, leaving, waiting, admin])

        group = generate(group(actor: owner, owner_id: owner.id, is_public: true))
        huddl = generate(huddl(actor: owner, group_id: group.id, max_attendees: 1))
        Communities.join_waitlist_huddl!(huddl, actor: leaving)
        Communities.join_waitlist_huddl!(huddl, actor: waiting)
        %{owner: owner, leaving: leaving, waiting: waiting, admin: admin, huddl: huddl}
      end)
    end

    test "suspension fills a seat confirmed while the account release is waiting", ctx do
      Sandbox.unboxed_run(Repo, fn ->
        suspend_during_cancellation(ctx, ctx.owner)

        assert [%{waitlisted_at: nil}] =
                 Communities.check_user_rsvp!(ctx.huddl.id, actor: ctx.waiting)

        assert [_] = promotion_notices(ctx.waiting)
      end)
    end

    test "suspension succeeds when the person has already left the waitlist", ctx do
      Sandbox.unboxed_run(Repo, fn ->
        suspend_during_cancellation(ctx, ctx.leaving)

        assert [%{waitlisted_at: %DateTime{}}] =
                 Communities.check_user_rsvp!(ctx.huddl.id, actor: ctx.waiting)

        assert [] = promotion_notices(ctx.waiting)
      end)
    end
  end

  describe "a spot taken as the person stops being able to hold one" do
    for ending <- [:leaving, :removal, :suspension, :account_deletion],
        spot <- [:rsvp, :waitlist] do
      @ending ending
      @spot spot

      test "#{ending} that commits first refuses the #{spot}" do
        Sandbox.unboxed_run(Repo, fn ->
          ctx = members_only_huddl(@spot)

          # The spot was allowed while the person could still hold it, then waited.
          assert {:error, error} =
                   commit_while_waiting(
                     fn -> :ok = end_it(@ending, ctx) end,
                     fn -> take_spot(@spot, ctx) end
                   )

          assert Exception.message(error) =~ "no longer available"
          assert_ended(@ending, ctx)
        end)
      end

      test "#{ending} releases a #{spot} that commits first" do
        Sandbox.unboxed_run(Repo, fn ->
          ctx = members_only_huddl(@spot)

          assert :ok =
                   commit_while_waiting(
                     fn -> {:ok, _huddl} = take_spot(@spot, ctx) end,
                     fn -> end_it(@ending, ctx) end
                   )

          assert_ended(@ending, ctx)
        end)
      end

      test "#{ending} and a #{spot} sent together never leave a spot" do
        Sandbox.unboxed_run(Repo, fn ->
          for _round <- 1..5 do
            ctx = members_only_huddl(@spot)

            assert [:ok, spot_result] =
                     run_simultaneously([
                       fn -> end_it(@ending, ctx) end,
                       fn -> take_spot(@spot, ctx) end
                     ])

            refute_deadlock(spot_result)
            assert_ended(@ending, ctx)
          end
        end)
      end
    end

    test "a queued RSVP lets the same person edit their display name" do
      Sandbox.unboxed_run(Repo, fn ->
        ctx = members_only_huddl(:rsvp)

        assert {:ok, _huddl} =
                 commit_while_waiting(
                   fn -> Communities.GroupLock.take(ctx.group.id) end,
                   fn -> take_spot(:rsvp, ctx) end,
                   fn ->
                     result =
                       Task.async(fn ->
                         Sandbox.unboxed_run(Repo, fn ->
                           Repo.transact(fn ->
                             Repo.query!("SET LOCAL lock_timeout = '1s'")

                             Accounts.update_display_name(ctx.member, "New name",
                               actor: ctx.member
                             )
                           end)
                         end)
                       end)
                       |> Task.await()

                     assert {:ok, %{display_name: "New name"}} = result
                   end
                 )
      end)
    end

    test "a spot on a huddl open to everyone does not wait for the leave" do
      Sandbox.unboxed_run(Repo, fn ->
        ctx = members_only_huddl(:rsvp, group: [is_public: true], huddl: [is_private: false])

        # No membership is needed for it, so none is locked: the RSVP goes
        # through while the leave is still uncommitted.
        Repo.transact(fn ->
          :ok = end_it(:leaving, ctx)
          rsvp = Task.async(fn -> Sandbox.unboxed_run(Repo, fn -> take_spot(:rsvp, ctx) end) end)
          assert {:ok, _huddl} = Task.await(rsvp, 5_000)
          {:ok, :done}
        end)

        assert [%{waitlisted_at: nil}] =
                 Communities.check_user_rsvp!(ctx.huddl.id, actor: ctx.member)
      end)
    end
  end

  describe "making a huddl members only" do
    for spot <- [:rsvp, :waitlist] do
      @spot spot

      test "the privacy edit releases a #{@spot} that commits first" do
        Sandbox.unboxed_run(Repo, fn ->
          ctx = members_only_huddl(@spot, group: [is_public: true])
          :ok = end_it(:leaving, ctx)

          assert {:ok, %{is_private: true}} =
                   commit_while_waiting(
                     fn -> assert {:ok, _} = take_spot(@spot, ctx) end,
                     fn ->
                       Communities.update_huddl(ctx.huddl, %{is_private: true}, actor: ctx.owner)
                     end
                   )

          assert_spot_gone(ctx)
        end)
      end
    end

    test "a leave can finish before the whole series is closed in place" do
      Sandbox.unboxed_run(Repo, fn ->
        ctx = series_with_spots(is_public: true)

        for date <- ctx.dates, do: Communities.rsvp_huddl!(date, actor: ctx.other_member)

        assert {:ok, _huddl} =
                 commit_while_waiting(
                   fn ->
                     Ash.get!(Communities.GroupMember, ctx.membership.id,
                       lock: "FOR UPDATE",
                       authorize?: false
                     )
                   end,
                   fn -> edit_all(ctx, %{is_private: true}) end,
                   fn -> assert :ok = end_it(:leaving, ctx) end
                 )

        for date <- ctx.dates do
          assert Ash.get!(Communities.Huddl, date.id, actor: ctx.owner).is_private
          assert [] = Communities.check_user_rsvp!(date.id, actor: ctx.member)

          assert [%{waitlisted_at: nil}] =
                   Communities.check_user_rsvp!(date.id, actor: ctx.other_member)
        end
      end)
    end
  end

  describe "making a group private" do
    test "a drop-in RSVP that commits first is released" do
      Sandbox.unboxed_run(Repo, fn ->
        ctx = members_only_huddl(:rsvp, group: [is_public: true])
        :ok = end_it(:leaving, ctx)

        assert {:ok, %{is_public: false}} =
                 commit_while_waiting(
                   fn -> assert {:ok, _} = take_spot(:rsvp, ctx) end,
                   fn -> make_group_private(ctx) end
                 )

        assert_spot_gone(ctx)
      end)
    end

    test "a drop-in RSVP waiting for the edit is refused" do
      Sandbox.unboxed_run(Repo, fn ->
        ctx = members_only_huddl(:rsvp, group: [is_public: true])
        :ok = end_it(:leaving, ctx)

        assert {:error, error} =
                 commit_while_waiting(
                   fn -> assert {:ok, %{is_public: false}} = make_group_private(ctx) end,
                   fn -> take_spot(:rsvp, ctx) end
                 )

        assert Exception.message(error) =~ "no longer available"
        assert_spot_gone(ctx)
      end)
    end

    test "a member leaving during the edit releases their spot in either commit order" do
      Sandbox.unboxed_run(Repo, fn ->
        for first <- [:leave, :edit] do
          ctx = members_only_huddl(:rsvp, group: [is_public: true])
          assert {:ok, _} = take_spot(:rsvp, ctx)
          leave = fn -> assert :ok = end_it(:leaving, ctx) end
          edit = fn -> assert {:ok, %{is_public: false}} = make_group_private(ctx) end

          case first do
            :leave -> commit_while_waiting(leave, edit)
            :edit -> commit_while_waiting(edit, leave)
          end

          assert_membership_and_spot_gone(ctx)
        end
      end)
    end
  end

  describe "several huddlz held at once are taken in one order" do
    for ending <- [:leaving, :removal, :suspension, :account_deletion] do
      @ending ending

      test "#{ending} while an organizer edits the whole series" do
        Sandbox.unboxed_run(Repo, fn ->
          ctx = series_with_spots()

          assert :ok =
                   commit_while_waiting(
                     fn -> assert {:ok, _huddl} = edit_all(ctx) end,
                     fn -> end_it(@ending, ctx) end
                   )

          for huddl <- ctx.dates do
            assert [] =
                     Communities.check_user_rsvp!(huddl.id, actor: ctx.member, authorize?: false)

            assert Ash.get!(Communities.Huddl, huddl.id, actor: ctx.owner).title ==
                     "Renamed series"
          end
        end)
      end
    end

    test "a leave holding the lowest date ID can finish before a higher-ID date is edited" do
      Sandbox.unboxed_run(Repo, fn ->
        ctx = series_with_spots()
        {lowest, highest} = Enum.min_max_by(ctx.dates, & &1.id)

        assert {:ok, %{title: "Renamed series"}} =
                 commit_while_waiting(
                   fn ->
                     Repo.query!("SELECT id FROM huddlz WHERE id = $1 FOR UPDATE", [
                       Ecto.UUID.dump!(lowest.id)
                     ])
                   end,
                   fn -> edit_all(%{ctx | huddl: highest}) end,
                   fn -> assert :ok = end_it(:leaving, ctx) end
                 )

        for huddl <- ctx.dates do
          assert [] = Communities.check_user_rsvp!(huddl.id, actor: ctx.member, authorize?: false)
        end
      end)
    end

    test "editing a series leaves a huddl in another group free to change" do
      Sandbox.unboxed_run(Repo, fn ->
        ctx = series_with_spots()
        other = members_only_huddl(:rsvp)

        # A row from before series belonged to groups can carry the same template ID.
        foreign = Ash.Seed.update!(other.huddl, %{huddl_template_id: ctx.huddl.huddl_template_id})

        assert {:ok, :done} =
                 Repo.transact(fn ->
                   assert {:ok, _huddl} = edit_all(ctx)

                   Task.async(fn ->
                     Sandbox.unboxed_run(Repo, fn ->
                       assert %{num_rows: 1} =
                                Repo.query!(
                                  "SELECT id FROM huddlz WHERE id = $1 FOR UPDATE NOWAIT",
                                  [
                                    Ecto.UUID.dump!(foreign.id)
                                  ]
                                )
                     end)
                   end)
                   |> Task.await()

                   {:ok, :done}
                 end)
      end)
    end

    test "permanent group deletion can finish before a first-time member deletes their account" do
      Sandbox.unboxed_run(Repo, fn ->
        ctx = members_only_huddl(:rsvp)
        Communities.rsvp_huddl!(ctx.huddl, actor: ctx.member)
        Communities.cancel_huddl!(ctx.huddl, nil, actor: ctx.owner)

        assert :ok =
                 commit_while_waiting(
                   fn -> Communities.GroupLock.take(ctx.group.id) end,
                   fn -> end_it(:account_deletion, ctx) end,
                   fn ->
                     assert {:ok, %{num_rows: 1}} =
                              Repo.query(
                                "SELECT id FROM group_members WHERE id = $1 FOR UPDATE NOWAIT",
                                [Ecto.UUID.dump!(ctx.membership.id)]
                              )

                     assert :ok = Communities.destroy_group(ctx.group, actor: ctx.owner)
                   end
                 )

        assert_membership_and_spot_gone(ctx)
      end)
    end

    test "a queued account closure preserves group ties until it can lock the group" do
      Sandbox.unboxed_run(Repo, fn ->
        ctx = account_and_group()

        invitation =
          Communities.invite_to_group!(ctx.group.id, ctx.person.id, :member, actor: ctx.owner)

        Communities.accept_group_invitation!(invitation, actor: ctx.person)

        assert {:ok, %{deleted_at: %DateTime{}}} =
                 commit_while_waiting(
                   fn ->
                     Ash.get!(Communities.Group, ctx.group.id,
                       action: :read_with_archived,
                       authorize?: false,
                       lock: "FOR NO KEY UPDATE"
                     )
                   end,
                   fn -> Accounts.delete_account(ctx.person, @password, actor: ctx.person) end,
                   fn ->
                     assert {:ok, %{num_rows: 1}} =
                              Repo.query(
                                "SELECT id FROM group_invitations WHERE id = $1 FOR UPDATE NOWAIT",
                                [Ecto.UUID.dump!(invitation.id)]
                              )
                   end
                 )

        assert_no_group_ties(ctx)
      end)
    end

    for ending <- [:leaving, :account_deletion] do
      @ending ending

      test "the owner deleting the group for good against #{ending} by a returning member" do
        Sandbox.unboxed_run(Repo, fn ->
          for _round <- 1..5 do
            ctx = returning(series_with_spots())
            # Drafts: their spots are released too, and they don't keep the group open.
            for huddl <- ctx.dates, do: Ash.Seed.update!(huddl, %{published_at: nil})

            assert [ended, :ok] =
                     run_simultaneously([
                       fn -> end_it(@ending, ctx) end,
                       fn -> Communities.destroy_group(ctx.group, actor: ctx.owner) end
                     ])

            # The membership may already be gone with the group.
            refute_deadlock(ended)
          end
        end)
      end
    end
  end

  describe "group closure, departures and ownership" do
    for action <- [:archive_group, :destroy_group] do
      @group_action action

      test "#{action} honors the owner's account closure" do
        Sandbox.unboxed_run(Repo, fn ->
          owner = generate(user(hashed_password: Bcrypt.hash_pwd_salt(@password)))
          cleanup_on_exit([owner])
          group = generate(group(actor: owner))

          assert {:error, error} =
                   commit_while_waiting(
                     fn -> Accounts.AccountLifecycleLock.take(owner.id, :exclusive) end,
                     fn -> apply(Communities, @group_action, [group, [actor: owner]]) end,
                     fn -> Accounts.delete_account!(owner, @password, actor: owner) end
                   )

          assert Exception.message(error) =~ "Account unavailable"

          assert %{archived_at: %DateTime{}} =
                   Ash.get!(Communities.Group, group.id,
                     action: :read_with_archived,
                     authorize?: false
                   )
        end)
      end
    end

    test "leaving honors the departing member's account closure" do
      Sandbox.unboxed_run(Repo, fn ->
        ctx = members_only_huddl(:rsvp)
        Communities.rsvp_huddl!(ctx.huddl, actor: ctx.member)

        assert {:error, error} =
                 commit_while_waiting(
                   fn -> Accounts.AccountLifecycleLock.take(ctx.member.id, :exclusive) end,
                   fn -> end_it(:leaving, ctx) end,
                   fn -> assert :ok = end_it(:account_deletion, ctx) end
                 )

        assert Exception.message(error) =~ "Account unavailable"
        assert_membership_and_spot_gone(ctx)
      end)
    end

    test "a departure uses the roster role committed by the ownership transfer" do
      Sandbox.unboxed_run(Repo, fn ->
        ctx = members_only_huddl(:rsvp)

        # Observe the decision without allowing the probe to modify the roster.
        departure =
          ctx.membership
          |> Ash.Changeset.for_destroy(:leave_group, %{}, actor: ctx.member)
          |> Ash.Changeset.before_action(&Ash.Changeset.add_error(&1, "departure probe"))

        assert {:error, error} =
                 commit_while_waiting(
                   fn ->
                     Communities.transfer_group_ownership!(ctx.group, ctx.member.id,
                       actor: ctx.owner
                     )
                   end,
                   fn -> Ash.destroy(departure, authorize?: false) end
                 )

        assert Exception.message(error) =~ "owners cannot leave their own group"
        current = Communities.get_group_member!(ctx.group.id, ctx.member.id, authorize?: false)
        assert current.role == :owner
        assert {:error, _} = Communities.leave_group(current, actor: ctx.member)
        assert {:error, _} = Communities.leave_group(current, authorize?: false)
      end)
    end

    test "a replacement invitation waits for a closing group before expiring the old offer" do
      Sandbox.unboxed_run(Repo, fn ->
        ctx = account_and_group()

        offer =
          Communities.invite_to_group!(ctx.group.id, ctx.person.id, :member, actor: ctx.owner)
          |> Ash.Seed.update!(%{expires_at: DateTime.add(DateTime.utc_now(), -1, :day)})

        assert {:error, error} =
                 commit_while_waiting(
                   fn -> Communities.GroupLock.take(ctx.group.id) end,
                   fn -> add_to_group(:invitation_by_account, ctx) end,
                   fn ->
                     assert %{num_rows: 1} =
                              Repo.query!(
                                "SELECT id FROM group_invitations WHERE id = $1 FOR UPDATE NOWAIT",
                                [Ecto.UUID.dump!(offer.id)]
                              )

                     :ok = Communities.destroy_group(ctx.group, actor: ctx.owner)
                   end
                 )

        assert Exception.message(error) =~ "archived or unavailable"
        assert [] = Communities.list_group_invitations!(ctx.group.id, authorize?: false)
      end)
    end

    test "a first departure waits for permanent group deletion" do
      Sandbox.unboxed_run(Repo, fn ->
        ctx = members_only_huddl(:rsvp)
        Communities.cancel_huddl!(ctx.huddl, nil, actor: ctx.owner)

        assert {:error, error} =
                 commit_while_waiting(
                   fn -> Communities.GroupLock.take(ctx.group.id) end,
                   fn -> end_it(:leaving, ctx) end,
                   fn ->
                     assert %{num_rows: 1} =
                              Repo.query!(
                                "SELECT id FROM group_members WHERE id = $1 FOR UPDATE NOWAIT",
                                [Ecto.UUID.dump!(ctx.membership.id)]
                              )

                     :ok = Communities.destroy_group(ctx.group, actor: ctx.owner)
                   end
                 )

        assert Exception.message(error) =~ "no longer available"
        assert_membership_gone(ctx)
      end)
    end
  end

  describe "membership changes sent together finish without a deadlock" do
    test "two members leaving" do
      Sandbox.unboxed_run(Repo, fn ->
        for _round <- 1..5 do
          owner = generate(user())
          members = [generate(user()), generate(user())]
          cleanup_on_exit([owner | members])

          {group, memberships} =
            generate_group_with_members(
              owner: owner,
              group: [is_public: false],
              members: Enum.map(members, &%{user: &1, role: :member})
            )

          huddlz =
            for _ <- 1..2,
                do: generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))

          for huddl <- huddlz,
              member <- members,
              do: Communities.rsvp_huddl!(huddl, actor: member)

          leaving =
            for {membership, member} <- Enum.zip(memberships, members) do
              fn -> Communities.leave_group(membership, actor: member) end
            end

          assert [:ok, :ok] = run_simultaneously(leaving)

          for huddl <- huddlz, member <- members do
            assert [] = Communities.check_user_rsvp!(huddl.id, actor: member)
          end
        end
      end)
    end

    test "leaving while the owner changes that member's role" do
      Sandbox.unboxed_run(Repo, fn ->
        # The role change is held behind the leave, the order that once
        # closed a cycle between the membership row and the group row.
        ctx = members_only_huddl(:rsvp)
        Communities.rsvp_huddl!(ctx.huddl, actor: ctx.member)

        role_change =
          commit_while_waiting(
            fn -> :ok = end_it(:leaving, ctx) end,
            fn -> Communities.change_member_role(ctx.membership, :organizer, actor: ctx.owner) end
          )

        refute_deadlock(role_change)
        assert_membership_and_spot_gone(ctx)

        for _round <- 1..5 do
          ctx = members_only_huddl(:rsvp)
          Communities.rsvp_huddl!(ctx.huddl, actor: ctx.member)

          assert [:ok, role_change] =
                   run_simultaneously([
                     fn -> end_it(:leaving, ctx) end,
                     fn ->
                       Communities.change_member_role(ctx.membership, :organizer,
                         actor: ctx.owner
                       )
                     end
                   ])

          refute_deadlock(role_change)
          assert_membership_and_spot_gone(ctx)
        end
      end)
    end

    for {action, label} <- [
          cancel_rsvp: "someone else gives up their seat",
          update: "an organizer edits the huddl",
          cancel: "an organizer cancels the huddl"
        ] do
      @action action

      test "leaving while #{label}" do
        Sandbox.unboxed_run(Repo, fn ->
          for _round <- 1..5 do
            # A full huddl: its creator and the member hold the two seats and
            # a second member waits, so both sides may hand a seat on.
            ctx = members_only_huddl(:rsvp, huddl: [max_attendees: 2])
            Communities.rsvp_huddl!(ctx.huddl, actor: ctx.member)
            Communities.join_waitlist_huddl!(ctx.huddl, actor: ctx.other_member)

            assert [:ok, {:ok, _huddl}] =
                     run_simultaneously([
                       fn -> end_it(:leaving, ctx) end,
                       fn -> carry_on(@action, ctx) end
                     ])

            if @action == :cancel do
              # A cancellation that came first keeps the spot as history.
              assert_membership_gone(ctx)
            else
              assert_membership_and_spot_gone(ctx)

              assert [%{waitlisted_at: nil}] =
                       Communities.check_user_rsvp!(ctx.huddl.id, actor: ctx.other_member)
            end
          end
        end)
      end
    end

    for {returning?, who} <- [{true, "a returning member"}, {false, "a member"}] do
      @returning returning?

      test "an owner archiving the group while #{who} deletes their account" do
        Sandbox.unboxed_run(Repo, fn ->
          for _round <- 1..5 do
            owner = generate(user())
            deleting = generate(user(hashed_password: Bcrypt.hash_pwd_salt(@password)))
            cleanup_on_exit([owner, deleting])

            {group, [membership]} =
              generate_group_with_members(
                owner: owner,
                group: [is_public: true],
                members: [%{user: deleting, role: :member}]
              )

            # Someone who left and came back has a closed reminder for the
            # group already, so leaving again writes nothing new against it.
            # Someone leaving for the first time writes that reminder.
            if @returning do
              :ok = Communities.leave_group(membership, actor: deleting)
              Communities.join_group!(group.id, actor: deleting)
            end

            assert [{:ok, %{deleted_at: %DateTime{}}}, :ok] =
                     run_simultaneously([
                       fn -> Accounts.delete_account(deleting, @password, actor: deleting) end,
                       fn -> Communities.archive_group(group, actor: owner) end
                     ])
          end
        end)
      end
    end

    test "anonymization can finish while another transaction references the account ID" do
      Sandbox.unboxed_run(Repo, fn ->
        %{person: person} = account_and_group()

        Repo.transact(fn ->
          # The same lock that PostgreSQL takes for a version's actor_id.
          Ash.get!(Accounts.User, person.id, lock: "FOR KEY SHARE", authorize?: false)

          task =
            Task.async(fn ->
              Sandbox.unboxed_run(Repo, fn ->
                Repo.transact(fn ->
                  Repo.query!("SET LOCAL lock_timeout = '1s'")
                  Accounts.delete_account(person, @password, actor: person)
                end)
              end)
            end)

          assert {:ok, %{deleted_at: %DateTime{}}} = Task.await(task)
          {:ok, :done}
        end)
      end)
    end

    test "account deletion retires the replacement picture that commits first" do
      Sandbox.unboxed_run(Repo, fn ->
        %{person: person} = account_and_group()

        picture = %{
          user_id: person.id,
          filename: "avatar.jpg",
          storage_path: "#{person.id}/first.jpg",
          size_bytes: 100,
          content_type: "image/jpeg"
        }

        Accounts.create_profile_picture!(picture, actor: person)

        assert {:ok, %{deleted_at: %DateTime{}}} =
                 commit_while_waiting(
                   fn ->
                     Accounts.replace_profile_picture!(
                       %{picture | storage_path: "#{person.id}/next.jpg"},
                       actor: person
                     )
                   end,
                   fn -> Accounts.delete_account(person, @password, actor: person) end
                 )

        assert [] = Accounts.list_profile_pictures!(person.id, authorize?: false)
      end)
    end

    test "account deletion revokes an API key whose creation commits first" do
      Sandbox.unboxed_run(Repo, fn ->
        %{person: person} = account_and_group()

        assert {:ok, %{deleted_at: %DateTime{}}} =
                 commit_while_waiting(
                   fn ->
                     Ash.create!(
                       Accounts.ApiKey,
                       %{name: "Laptop", expires_at: DateTime.add(DateTime.utc_now(), 7, :day)},
                       actor: person
                     )
                   end,
                   fn -> Accounts.delete_account(person, @password, actor: person) end
                 )

        refute Ash.exists?(Accounts.ApiKey, actor: person)
      end)
    end

    for write <- [:membership, :invitation_by_account, :invitation_by_email] do
      @write write

      test "account deletion cleans up a #{write} that commits first" do
        Sandbox.unboxed_run(Repo, fn ->
          ctx = account_and_group()

          assert {:ok, %{deleted_at: %DateTime{}}} =
                   commit_while_waiting(
                     fn -> assert {:ok, _} = add_to_group(@write, ctx) end,
                     fn -> Accounts.delete_account(ctx.person, @password, actor: ctx.person) end
                   )

          assert_no_group_ties(ctx)
        end)
      end

      test "a #{write} queued for an account being deleted rechecks its recipient" do
        Sandbox.unboxed_run(Repo, fn ->
          ctx = account_and_group()

          assert {:error, _} =
                   commit_while_waiting(
                     fn -> Accounts.delete_account!(ctx.person, @password, actor: ctx.person) end,
                     fn -> add_to_group(@write, ctx) end
                   )

          assert_no_group_ties(ctx)
        end)
      end
    end

    test "suspension rechecks the administrator after their own deletion commits" do
      Sandbox.unboxed_run(Repo, fn ->
        ctx = members_only_huddl(:rsvp)
        Communities.rsvp_huddl!(ctx.huddl, actor: ctx.member)
        Communities.add_member!(ctx.group.id, ctx.admin.id, "member", actor: ctx.owner)
        Communities.rsvp_huddl!(ctx.huddl, actor: ctx.admin)

        assert {:error, _} =
                 commit_while_waiting(
                   fn -> Accounts.delete_account!(ctx.admin, @password, actor: ctx.admin) end,
                   fn -> Accounts.suspend_user(ctx.member, "Spam", actor: ctx.admin) end
                 )

        assert [_spot] = Communities.check_user_rsvp!(ctx.huddl.id, actor: ctx.member)
      end)
    end

    test "an organizer adding a member while deleting their own account" do
      Sandbox.unboxed_run(Repo, fn ->
        for _round <- 1..5 do
          owner = generate(user())
          organizer = generate(user(hashed_password: Bcrypt.hash_pwd_salt(@password)))
          newcomer = generate(user())
          cleanup_on_exit([owner, organizer, newcomer])

          {group, _memberships} =
            generate_group_with_members(
              owner: owner,
              group: [is_public: false],
              members: [%{user: organizer, role: :organizer}]
            )

          assert [{:ok, %{deleted_at: %DateTime{}}}, added] =
                   run_simultaneously([
                     fn ->
                       Accounts.delete_account(organizer, @password, actor: organizer)
                     end,
                     fn ->
                       Communities.add_member(group.id, newcomer.id, "member", actor: organizer)
                     end
                   ])

          refute_deadlock(added)
        end
      end)
    end

    test "a member deleting their account while someone else RSVPs" do
      Sandbox.unboxed_run(Repo, fn ->
        for _round <- 1..5 do
          owner = generate(user())
          deleting = generate(user(hashed_password: Bcrypt.hash_pwd_salt(@password)))
          other = generate(user())
          cleanup_on_exit([owner, deleting, other])

          {group, _memberships} =
            generate_group_with_members(
              owner: owner,
              group: [is_public: false],
              members: [%{user: deleting, role: :member}, %{user: other, role: :member}]
            )

          huddl = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))
          Communities.rsvp_huddl!(huddl, actor: deleting)

          assert [{:ok, %{deleted_at: %DateTime{}}}, {:ok, _huddl}] =
                   run_simultaneously([
                     fn -> Accounts.delete_account(deleting, @password, actor: deleting) end,
                     fn -> Communities.rsvp_huddl(huddl, actor: other) end
                   ])

          assert [] = Communities.check_user_rsvp!(huddl.id, actor: deleting, authorize?: false)
          assert [_spot] = Communities.check_user_rsvp!(huddl.id, actor: other)
        end
      end)
    end

    test "an owner deleting their account while an organizer leaves" do
      Sandbox.unboxed_run(Repo, fn ->
        for _round <- 1..5 do
          owner = generate(user(hashed_password: Bcrypt.hash_pwd_salt(@password)))
          organizer = generate(user())
          cleanup_on_exit([owner, organizer])

          {group, [membership]} =
            generate_group_with_members(
              owner: owner,
              group: [is_public: false],
              members: [%{user: organizer, role: :organizer}]
            )

          # The organizer holds a spot on a draft the deletion destroys and
          # on a huddl it cancels.
          generate(
            huddl(group_id: group.id, creator_id: organizer.id, actor: organizer, draft: true)
          )

          upcoming = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))
          Communities.rsvp_huddl!(upcoming, actor: organizer)

          assert [{:ok, %{deleted_at: %DateTime{}}}, :ok] =
                   run_simultaneously([
                     fn -> Accounts.delete_account(owner, @password, actor: owner) end,
                     fn -> Communities.leave_group(membership, actor: organizer) end
                   ])
        end
      end)
    end
  end

  # A members-only huddl and two members who hold no spot yet; the tests
  # follow the first. For a waitlist place the huddl is already full: its
  # creator has the only seat.
  defp members_only_huddl(spot, opts \\ []) do
    owner = generate(user())
    member = generate(user(hashed_password: Bcrypt.hash_pwd_salt(@password)))
    other_member = generate(user())
    admin = generate(user(role: :admin, hashed_password: Bcrypt.hash_pwd_salt(@password)))
    cleanup_on_exit([owner, member, other_member, admin])

    {group, [membership, _other]} =
      generate_group_with_members(
        owner: owner,
        group: Keyword.get(opts, :group, is_public: false),
        members: [%{user: member, role: :member}, %{user: other_member, role: :member}]
      )

    capacity = if spot == :waitlist, do: [max_attendees: 1], else: []

    huddl =
      [group_id: group.id, creator_id: owner.id, actor: owner]
      |> Keyword.merge(capacity)
      |> Keyword.merge(Keyword.get(opts, :huddl, []))
      |> huddl()
      |> generate()

    %{
      owner: owner,
      member: member,
      other_member: other_member,
      admin: admin,
      group: group,
      membership: membership,
      huddl: huddl
    }
  end

  defp account_and_group do
    owner = generate(user())
    person = generate(user(hashed_password: Bcrypt.hash_pwd_salt(@password)))
    cleanup_on_exit([owner, person])
    group = generate(group(owner_id: owner.id, is_public: false, actor: owner))
    %{owner: owner, person: person, group: group}
  end

  defp add_to_group(:membership, ctx),
    do: Communities.add_member(ctx.group.id, ctx.person.id, "member", actor: ctx.owner)

  defp add_to_group(:invitation_by_account, ctx),
    do: Communities.invite_to_group(ctx.group.id, ctx.person.id, :member, actor: ctx.owner)

  defp add_to_group(:invitation_by_email, ctx),
    do:
      Communities.invite_to_group_by_email(ctx.group.id, ctx.person.email, :member,
        actor: ctx.owner
      )

  defp assert_no_group_ties(ctx) do
    assert {:ok, nil} =
             Communities.get_group_member(ctx.group.id, ctx.person.id,
               authorize?: false,
               not_found_error?: false
             )

    assert [] = Communities.list_group_invitations!(ctx.group.id, actor: ctx.owner)
  end

  defp make_group_private(ctx),
    do: Ash.update(ctx.group, %{is_public: false}, action: :update_details, actor: ctx.owner)

  defp take_spot(:rsvp, ctx), do: Communities.rsvp_huddl(ctx.huddl, actor: ctx.member)

  defp take_spot(:waitlist, ctx),
    do: Communities.join_waitlist_huddl(ctx.huddl, actor: ctx.member)

  # The four ways a person stops being able to hold a members-only spot.
  defp end_it(:leaving, ctx), do: Communities.leave_group(ctx.membership, actor: ctx.member)

  defp end_it(:removal, ctx) do
    Communities.remove_member(ctx.membership, ctx.group.id, ctx.member.id, actor: ctx.owner)
  end

  defp end_it(:suspension, ctx) do
    with {:ok, _user} <- Accounts.suspend_user(ctx.member, "Spam", actor: ctx.admin), do: :ok
  end

  defp end_it(:account_deletion, ctx) do
    with {:ok, _user} <- Accounts.delete_account(ctx.member, @password, actor: ctx.member),
         do: :ok
  end

  defp assert_ended(:suspension, ctx), do: assert_spot_gone(ctx)
  defp assert_ended(_ending, ctx), do: assert_membership_and_spot_gone(ctx)

  # A weekly series of members-only huddlz, the member going to every date.
  defp series_with_spots(group_opts \\ [is_public: false]) do
    first = Date.add(Date.utc_today(), 3)
    repeat_until = Date.add(first, 22)

    ctx =
      Oban.Testing.with_testing_mode(:inline, fn ->
        members_only_huddl(:rsvp,
          group: group_opts,
          huddl: [
            date: first,
            is_recurring: true,
            frequency: "weekly",
            repeat_until: repeat_until
          ]
        )
      end)

    dates = [ctx.huddl | RecurrenceHelper.future_instances(ctx.huddl)]
    assert length(dates) > 2
    for huddl <- dates, do: Communities.rsvp_huddl!(huddl, actor: ctx.member)

    Map.merge(ctx, %{dates: dates, repeat_until: repeat_until})
  end

  # Someone who left and came back has a closed reminder for the group
  # already; someone leaving for the first time writes one.
  defp returning(ctx) do
    :ok = end_it(:leaving, ctx)

    membership =
      generate(
        group_member(
          group_id: ctx.group.id,
          user_id: ctx.member.id,
          role: :member,
          actor: ctx.owner
        )
      )

    for huddl <- ctx.dates, do: Communities.rsvp_huddl!(huddl, actor: ctx.member)
    %{ctx | membership: membership}
  end

  defp edit_all(ctx, changes \\ %{title: "Renamed series"}) do
    Communities.update_huddl(
      ctx.huddl,
      Map.merge(changes, %{
        edit_type: "all",
        repeat_until: ctx.repeat_until,
        frequency: "weekly"
      }),
      actor: ctx.owner
    )
  end

  defp carry_on(:cancel_rsvp, ctx), do: Communities.cancel_rsvp_huddl(ctx.huddl, actor: ctx.owner)

  defp carry_on(:update, ctx),
    do: Communities.update_huddl(ctx.huddl, %{title: "Moved upstairs"}, actor: ctx.owner)

  defp carry_on(:cancel, ctx),
    do: Communities.cancel_huddl(ctx.huddl, "Called off", actor: ctx.owner)

  defp assert_membership_and_spot_gone(ctx) do
    assert_spot_gone(ctx)
    assert_membership_gone(ctx)
  end

  defp assert_spot_gone(ctx) do
    assert [] = Communities.check_user_rsvp!(ctx.huddl.id, actor: ctx.member, authorize?: false)
  end

  defp assert_membership_gone(ctx) do
    assert {:ok, nil} =
             Communities.get_membership_in_group(ctx.group.id,
               actor: ctx.member,
               not_found_error?: false
             )
  end

  # Runs `first` and keeps its transaction open until `second`, on its own
  # connection, is waiting on a lock that transaction holds. Then commits and
  # returns what `second` returned.
  defp commit_while_waiting(first, second, while_waiting \\ fn -> :ok end) do
    parent = self()

    {:ok, waiting} =
      Repo.transact(fn ->
        first.()
        task = Task.async(fn -> on_own_connection(parent, second) end)
        assert_receive {:connected, _task, pid}, 5_000
        send(task.pid, :go)
        wait_for_lock(pid, System.monotonic_time(:millisecond) + 5_000)
        while_waiting.()
        {:ok, task}
      end)

    Task.await(waiting, 10_000)
  end

  defp run_simultaneously(funs) do
    parent = self()
    tasks = Enum.map(funs, fn fun -> Task.async(fn -> on_own_connection(parent, fun) end) end)

    connection_ids =
      Enum.map(tasks, fn task ->
        pid = task.pid
        assert_receive {:connected, ^pid, connection_id}, 5_000
        connection_id
      end)

    assert length(Enum.uniq(connection_ids)) == length(funs)
    Enum.each(tasks, &send(&1.pid, :go))
    Task.await_many(tasks, 15_000)
  end

  # Outside the shared sandbox, so the caller contends for real row locks.
  defp on_own_connection(parent, fun) do
    Sandbox.unboxed_run(Repo, fn ->
      %{rows: [[connection_id]]} = Repo.query!("SELECT pg_backend_pid()")
      send(parent, {:connected, self(), connection_id})

      receive do
        :go -> fun.()
      after
        5_000 -> flunk("start signal was not received")
      end
    end)
  end

  defp refute_deadlock({:error, error}) do
    refute Exception.message(error) =~ "deadlock",
           "unexpected PostgreSQL deadlock: #{Exception.message(error)}"
  end

  defp refute_deadlock(_result), do: :ok

  defp suspend_during_cancellation(ctx, cancelling) do
    parent = self()

    # Keep the cancellation uncommitted until suspension has enumerated the
    # person's old spot and is waiting for this transaction's huddl lock.
    {:ok, suspension} =
      Repo.transact(fn ->
        Communities.cancel_rsvp_huddl!(ctx.huddl, actor: cancelling)

        task = Task.async(fn -> suspend_on_own_connection(ctx, parent) end)
        assert_receive {:suspending, pid}, 5_000
        wait_for_lock(pid, System.monotonic_time(:millisecond) + 5_000)
        {:ok, task}
      end)

    assert {:ok, %{suspended_at: %DateTime{}}} = Task.await(suspension, 10_000)
  end

  defp suspend_on_own_connection(ctx, parent) do
    Sandbox.unboxed_run(Repo, fn ->
      %{rows: [[pid]]} = Repo.query!("SELECT pg_backend_pid()")
      send(parent, {:suspending, pid})
      Accounts.suspend_user(ctx.leaving, "Spam", actor: ctx.admin)
    end)
  end

  defp wait_for_lock(pid, deadline) do
    %{rows: [[blocked?]]} =
      Repo.query!("SELECT pg_backend_pid() = ANY(pg_blocking_pids($1))", [pid])

    unless blocked? do
      assert System.monotonic_time(:millisecond) < deadline,
             "the second transaction did not wait for the first"

      Process.sleep(10)
      wait_for_lock(pid, deadline)
    end
  end

  defp promotion_notices(user) do
    Notifications.list_for_user!(actor: user, page: false)
    |> Enum.filter(&(&1.trigger == "waitlist_promoted"))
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
    Repo.query!("DELETE FROM profile_pictures WHERE user_id = ANY($1::uuid[])", [uuids])
    Repo.query!("DELETE FROM users WHERE id = ANY($1::uuid[])", [uuids])
  end
end
