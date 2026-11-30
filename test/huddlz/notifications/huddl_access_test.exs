defmodule Huddlz.Notifications.HuddlAccessTest do
  use Huddlz.DataCase, async: true
  use Oban.Testing, repo: Huddlz.Repo

  alias Huddlz.Communities
  alias Huddlz.Notifications
  alias Huddlz.Notifications.DeliverWorker

  setup do
    owner = generate(user(role: :user))
    attendee = generate(user(role: :user))
    group = generate(group(owner_id: owner.id, actor: owner, is_public: true))

    [open, closed] =
      for title <- ["Open Date", "Closed Date"] do
        generate(huddl(title: title, group_id: group.id, actor: owner))
      end

    %{owner: owner, attendee: attendee, group: group, open: open, closed: closed}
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
      refute_received {:email, %{subject: "Recurring series updated: " <> _}}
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
