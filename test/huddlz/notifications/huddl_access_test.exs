defmodule Huddlz.Notifications.HuddlAccessTest do
  use Huddlz.DataCase, async: true
  use Oban.Testing, repo: Huddlz.Repo

  alias Huddlz.Communities
  alias Huddlz.Communities.HuddlAttendee
  alias Huddlz.Notifications
  alias Huddlz.Notifications.DeliverWorker
  alias Huddlz.Notifications.HuddlAccess

  setup do
    owner = generate(user(role: :user))
    attendee = generate(user(role: :user))
    group = generate(group(owner_id: owner.id, actor: owner, is_public: true))

    start = Date.add(eastern_today(), 7)

    open =
      generate(
        huddl(
          title: "Open Date",
          group_id: group.id,
          actor: owner,
          date: start,
          is_recurring: true,
          frequency: "weekly",
          repeat_until: Date.add(start, 7)
        )
      )

    closed =
      generate(
        huddl(
          title: "Closed Date",
          group_id: group.id,
          actor: owner,
          date: Date.add(start, 7),
          huddl_template_id: open.huddl_template_id
        )
      )

    %{owner: owner, attendee: attendee, group: group, open: open, closed: closed}
  end

  test "the batch agrees with authorized page reads across roles and lifecycle states", ctx do
    organizer = generate(user())
    member = generate(user())
    waitlisted = generate(user())
    outsider = generate(user())
    people = [ctx.owner, organizer, member, ctx.attendee, waitlisted, outsider]

    for {person, role} <- [{organizer, :organizer}, {member, :member}] do
      generate(
        group_member(group_id: ctx.group.id, user_id: person.id, role: role, actor: ctx.owner)
      )
    end

    now = DateTime.utc_now()

    ids =
      for private <- [false, true],
          {published, cancelled} <- [{nil, nil}, {now, nil}, {now, now}] do
        huddl =
          generate(
            huddl(group_id: ctx.group.id, actor: ctx.owner, draft: true, is_private: private)
          )

        Ash.Seed.update!(huddl, %{published_at: published, cancelled_at: cancelled})
        Ash.Seed.seed!(HuddlAttendee, %{huddl_id: huddl.id, user_id: ctx.attendee.id})

        Ash.Seed.seed!(HuddlAttendee, %{
          huddl_id: huddl.id,
          user_id: waitlisted.id,
          waitlisted_at: now
        })

        huddl.id
      end

    for public <- [true, false], archived_at <- [nil, now] do
      Repo.get!(Huddlz.Communities.Group, ctx.group.id)
      |> Ash.Seed.update!(%{is_public: public, archived_at: archived_at})

      expected =
        for person <- people,
            id <- HuddlAccess.readable_ids(ids, person),
            into: MapSet.new(),
            do: {person.id, id}

      assert HuddlAccess.readable_pairs(Enum.map(people, & &1.id), ids) == expected
    end
  end

  test "a batch skips suspended and deleted accounts and checks each stored calendar entry",
       ctx do
    suspended = generate(user())
    deleted = generate(user())
    Ash.Seed.update!(suspended, %{suspended_at: DateTime.utc_now()})
    Ash.Seed.update!(deleted, %{deleted_at: DateTime.utc_now()})
    Communities.update_huddl!(ctx.closed, %{is_private: true}, actor: ctx.owner)

    payload =
      ctx
      |> summary()
      |> Map.delete("calendar_huddlz")
      |> Map.put(:calendar_huddlz, [%{huddl_id: ctx.closed.id}])

    assert :ok =
             Notifications.deliver_many(
               [ctx.owner.id, ctx.attendee.id, suspended.id, deleted.id],
               :huddl_series_updated,
               payload
             )

    assert [job] =
             Enum.filter(
               all_enqueued(worker: DeliverWorker),
               &(&1.args["trigger"] == "huddl_series_updated")
             )

    assert job.args["user_id"] == ctx.owner.id
    assert job.args["payload"]["calendar_huddlz"] == [%{"huddl_id" => ctx.closed.id}]

    assert :ok =
             Notifications.deliver_many(
               [suspended.id, deleted.id],
               :huddl_updated,
               entry(ctx.open, ctx.group)
             )

    refute Enum.any?(
             all_enqueued(worker: DeliverWorker),
             &(&1.args["trigger"] == "huddl_updated")
           )
  end

  describe "a series summary" do
    test "is not raised when one of its calendar entries cannot be opened", ctx do
      Communities.update_huddl!(ctx.closed, %{is_private: true}, actor: ctx.owner)

      assert {:ok, :skipped} =
               Notifications.deliver(ctx.attendee, :huddl_series_updated, summary(ctx))

      assert [] = Notifications.list_for_user!(actor: ctx.attendee)
    end

    test "is not emailed once a calendar entry closes while the email waits", ctx do
      assert {:ok, %Oban.Job{} = job} =
               Notifications.deliver(ctx.attendee, :huddl_series_updated, summary(ctx))

      Communities.update_huddl!(ctx.closed, %{is_private: true}, actor: ctx.owner)

      assert :ok = perform_job(DeliverWorker, job.args)
      refute_received {:email, _}
    end

    test "a closed group leaves an unavailable inbox item and suppresses the queued email", ctx do
      Ash.Seed.seed!(HuddlAttendee, %{huddl_id: ctx.open.id, user_id: ctx.attendee.id})
      payload = summary(ctx)

      assert {:ok, %Oban.Job{}} =
               Notifications.deliver(ctx.attendee, :huddl_series_updated, payload)

      Ash.Seed.update!(ctx.open, %{cancelled_at: DateTime.utc_now()})
      Ash.Seed.update!(ctx.group, %{is_public: false})

      assert [
               %{
                 title: "Huddl update",
                 description: nil,
                 source_url: nil,
                 payload: payload_in_inbox
               }
             ] =
               Notifications.list_for_user!(actor: ctx.attendee)

      assert payload_in_inbox == %{}
      assert :skipped = Notifications.deliver_now(ctx.attendee, :huddl_series_updated, payload)
    end

    test "a detached date follows the recipient's ordinary huddl preference", ctx do
      payload = summary(ctx)
      Ash.Seed.update!(ctx.open, %{huddl_template_id: nil})

      for {ordinary?, expected} <- [{true, :sent}, {false, :skipped}] do
        user = %{
          ctx.attendee
          | notification_preferences: %{
              "huddl_updated" => ordinary?,
              "huddl_series_updated" => not ordinary?
            }
        }

        assert Notifications.deliver_now(user, :huddl_series_updated, payload) == expected
      end

      assert_received {:email, %{subject: "Updated: Open Date"}}
      refute_received {:email, _}
    end

    test "a summary without calendar dates can be delivered", ctx do
      payload = Map.put(summary(ctx), "calendar_huddlz", nil)
      assert :sent = Notifications.deliver_now(ctx.attendee, :huddl_series_updated, payload)
      assert_received {:email, %{subject: "Recurring series updated: Open Date", attachments: []}}
    end

    test "is emailed while every date it names can be opened", ctx do
      assert {:ok, %Oban.Job{} = job} =
               Notifications.deliver(ctx.attendee, :huddl_series_updated, summary(ctx))

      assert :ok = perform_job(DeliverWorker, job.args)
      assert_received {:email, %{subject: "Recurring series updated: Open Date"}}
    end
  end

  describe "a payload that carries a huddl's details without its id" do
    test "cannot be raised, so a new trigger cannot skip the check", ctx do
      assert_raise ArgumentError, ~r/huddl_id/, fn ->
        Notifications.deliver(ctx.attendee, :social_connection_stopped, %{
          "group_name" => ctx.group.name,
          "huddl_title" => "Open Date"
        })
      end
    end

    test "cannot be raised under atom keys either", ctx do
      assert_raise ArgumentError, ~r/huddl_id/, fn ->
        Notifications.deliver(ctx.attendee, :social_connection_stopped, %{
          group_name: to_string(ctx.group.name),
          huddl_title: "Open Date"
        })
      end
    end

    test "is checked the same under atom keys, each listed date included", ctx do
      nameless = ctx.closed |> entry(ctx.group) |> Map.delete("huddl_id")
      listed = [entry(ctx.open, ctx.group), nameless]

      assert_raise ArgumentError, ~r/huddl_id/, fn ->
        payload = ctx |> summary() |> Map.delete("calendar_huddlz")

        Notifications.deliver(
          ctx.attendee,
          :huddl_series_updated,
          Map.put(payload, :calendar_huddlz, listed)
        )
      end
    end

    test "cannot be raised with a calendar entry that names no huddl", ctx do
      nameless = ctx.closed |> entry(ctx.group) |> Map.delete("huddl_id")
      payload = Map.put(summary(ctx), "calendar_huddlz", [entry(ctx.open, ctx.group), nameless])

      assert_raise ArgumentError, ~r/huddl_id/, fn ->
        Notifications.deliver(ctx.attendee, :huddl_series_updated, payload)
      end
    end

    test "is not emailed from a job queued before the id was required", ctx do
      assert :skipped =
               Notifications.deliver_now(ctx.attendee, :social_connection_stopped, %{
                 "group_name" => to_string(ctx.group.name),
                 "group_slug" => to_string(ctx.group.slug),
                 "channel_name" => "#general",
                 "platform" => "Slack",
                 "huddl_title" => "Open Date"
               })

      refute_received {:email, _}
    end
  end

  test "a notification that names no huddl is not about one", ctx do
    assert {:ok, %Oban.Job{}} =
             Notifications.deliver(ctx.attendee, :group_member_added, %{
               "group_name" => ctx.group.name,
               "group_slug" => ctx.group.slug
             })
  end

  defp summary(ctx) do
    ctx.open
    |> entry(ctx.group)
    |> Map.put("calendar_huddlz", [entry(ctx.open, ctx.group), entry(ctx.closed, ctx.group)])
  end

  defp entry(huddl, group) do
    %{
      "huddl_id" => huddl.id,
      "huddl_title" => to_string(huddl.title),
      "starts_at_iso" => DateTime.to_iso8601(huddl.starts_at),
      "ends_at_iso" => DateTime.to_iso8601(huddl.ends_at),
      "time_zone" => huddl.time_zone,
      "group_name" => to_string(group.name),
      "group_slug" => to_string(group.slug),
      "changed_fields" => ["title"]
    }
  end
end
