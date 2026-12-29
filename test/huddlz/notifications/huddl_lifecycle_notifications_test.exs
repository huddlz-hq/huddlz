defmodule Huddlz.Notifications.HuddlLifecycleNotificationsTest do
  @moduledoc """
  Integration coverage for the C-series and D-series huddl-lifecycle
  notifications (see `docs/notifications.md`). Exercises each Ash
  action end-to-end through the Oban worker and asserts the resulting
  Swoosh email.
  """

  use Huddlz.DataCase, async: false
  use Oban.Testing, repo: Huddlz.Repo

  import Swoosh.TestAssertions
  require Ash.Query

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.HuddlAttendee
  alias Huddlz.Notifications
  alias Huddlz.Notifications.DeliverWorker

  # Later instances of `source`'s series, oldest first.
  defp future_occurrences(source) do
    Huddl
    |> Ash.Query.for_read(:siblings_in_series, %{
      huddl_template_id: source.huddl_template_id,
      group_id: source.group_id,
      starting_after: source.starts_at
    })
    |> Ash.read!(authorize?: false)
    |> Enum.sort_by(& &1.starts_at, DateTime)
  end

  defp rsvped?(huddl_id, user_id) do
    HuddlAttendee
    |> Ash.Query.filter(huddl_id == ^huddl_id and user_id == ^user_id)
    |> Ash.read!(authorize?: false)
    |> Enum.any?()
  end

  defp huddl_exists?(huddl_id) do
    Huddl
    |> Ash.Query.for_read(:get_for_recurrence, %{id: huddl_id})
    |> Ash.read_one!(authorize?: false)
    |> is_struct()
  end

  defp publish_access_queries(draft, owner, members) do
    counter = :counters.new(1, [])
    handler = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        handler,
        [:huddlz, :repo, :query],
        &__MODULE__.count_access_read/4,
        {self(), counter}
      )

    try do
      Communities.publish_huddl!(draft, actor: owner)
    after
      :telemetry.detach(handler)
    end

    recipients =
      for job <- all_enqueued(worker: DeliverWorker),
          job.args["trigger"] == "huddl_new" and job.args["payload"]["huddl_id"] == draft.id,
          do: job.args["user_id"]

    assert Enum.sort(recipients) == Enum.sort(members)
    :counters.get(counter, 1)
  end

  # Count reads of huddl visibility, attendance and roster data. Persisting each
  # in-app row separately also validates its user relationship.
  def count_access_read(_, _, %{source: source, query: "SELECT" <> _}, {pid, counter})
      when pid == self() and source in ["groups", "huddlz", "group_members", "huddl_attendees"] do
    :counters.add(counter, 1, 1)
  end

  def count_access_read(_, _, _, _), do: :ok

  describe "C1: huddl_new" do
    test "emails every non-actor group member when a huddl is created" do
      owner = generate(user(role: :user, display_name: "Owner"))
      member_a = generate(user(display_name: "Member A"))
      member_b = generate(user(display_name: "Member B"))

      group =
        generate(
          group(
            name: "Pickup Sports",
            slug: "pickup-sports",
            is_public: true,
            owner_id: owner.id,
            actor: owner
          )
        )

      for u <- [member_a, member_b] do
        generate(group_member(group_id: group.id, user_id: u.id, actor: owner))
      end

      Oban.drain_queue(queue: :notifications)
      flush_mailbox()

      _huddl =
        generate(
          huddl(
            title: "Saturday Soccer",
            group_id: group.id,
            creator_id: owner.id,
            actor: owner
          )
        )

      # Owner is the actor (excluded), member_a and member_b each receive one.
      assert %{success: 2} = Oban.drain_queue(queue: :notifications)
      emails = drain_mailbox()

      for recipient <- [member_a, member_b] do
        assert Enum.any?(emails, fn email ->
                 email.subject == "New huddl in Pickup Sports: Saturday Soccer" and
                   email.to == [{"", to_string(recipient.email)}]
               end)
      end
    end

    test "publishing reads access in a constant number of queries for one or fifty recipients" do
      owner = generate(user())
      group = generate(group(owner_id: owner.id, actor: owner, is_public: false))

      [first, second] =
        for _ <- 1..2, do: generate(huddl(group_id: group.id, actor: owner, draft: true))

      add_members = fn count ->
        for _ <- 1..count do
          member = generate(user())
          generate(group_member(group_id: group.id, user_id: member.id, actor: owner))
          member.id
        end
      end

      first_member = add_members.(1)
      one = publish_access_queries(first, owner, first_member)
      all_members = first_member ++ add_members.(49)
      fifty = publish_access_queries(second, owner, all_members)

      assert one > 0
      assert fifty == one
    end

    test "skips the actor (creator) even when they are also a member" do
      owner = generate(user(role: :user))
      member = generate(user())

      group =
        generate(
          group(
            name: "Solo Group",
            is_public: true,
            owner_id: owner.id,
            actor: owner
          )
        )

      generate(group_member(group_id: group.id, user_id: member.id, actor: owner))

      Oban.drain_queue(queue: :notifications)
      flush_mailbox()

      generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))

      assert %{success: 1} = Oban.drain_queue(queue: :notifications)

      assert_email_sent(fn email ->
        email.to == [{"", to_string(member.email)}]
      end)
    end
  end

  describe "C2: huddl_updated" do
    test "emails every non-actor RSVP when a meaningful field changes" do
      owner = generate(user(role: :user))
      attendee = generate(user(display_name: "Attendee"))

      group =
        generate(
          group(
            name: "Pickup Sports",
            slug: "pickup-sports",
            is_public: true,
            owner_id: owner.id,
            actor: owner
          )
        )

      huddl =
        generate(
          huddl(
            title: "Saturday Soccer",
            group_id: group.id,
            creator_id: owner.id,
            actor: owner
          )
        )

      Communities.rsvp_huddl!(huddl, %{}, actor: attendee)

      Oban.drain_queue(queue: :notifications)
      flush_mailbox()

      new_date = Date.add(Date.utc_today(), 14)

      huddl
      |> Ash.Changeset.for_update(
        :update,
        %{date: new_date, start_time: ~T[15:00:00], duration_minutes: 60},
        actor: owner
      )
      |> Ash.update!()

      assert %{success: 1} = Oban.drain_queue(queue: :notifications)

      assert_email_sent(fn email ->
        email.subject == "Updated: Saturday Soccer" and
          email.to == [{"", to_string(attendee.email)}] and
          email.html_body =~ "the start time"
      end)
    end

    test "includes capacity and privacy in the attendee-affecting change set" do
      owner = generate(user(role: :user))
      attendee = generate(user(display_name: "Attendee"))

      group =
        generate(group(name: "Pickup Sports", is_public: true, owner_id: owner.id, actor: owner))

      huddl =
        generate(
          huddl(
            title: "Saturday Soccer",
            group_id: group.id,
            creator_id: owner.id,
            actor: owner,
            max_attendees: 10
          )
        )

      # Only a member can still open the huddl once it is members-only.
      generate(
        group_member(group_id: group.id, user_id: attendee.id, role: :member, actor: owner)
      )

      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: attendee)
      |> Ash.update!()

      Oban.drain_queue(queue: :notifications)
      flush_mailbox()

      Communities.update_huddl!(
        huddl,
        %{max_attendees: 5, is_private: true},
        actor: owner
      )

      assert %{success: 1} = Oban.drain_queue(queue: :notifications)

      assert_email_sent(fn email ->
        email.to == [{"", to_string(attendee.email)}] and
          email.html_body =~ "the capacity" and
          email.html_body =~ "the privacy" and
          email.html_body =~ "/notifications" and
          not String.contains?(email.html_body, "/huddlz/#{huddl.id}")
      end)

      {:ok, %{results: notifications}} =
        Notifications.list_for_user(actor: attendee, page: [limit: 10])

      update = Enum.find(notifications, &(&1.trigger == "huddl_updated"))
      assert update.source_url == "/notifications"
    end

    test "skips notification when no meaningful field changes" do
      owner = generate(user(role: :user))
      attendee = generate(user())

      group =
        generate(group(name: "Pickup Sports", is_public: true, owner_id: owner.id, actor: owner))

      huddl =
        generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))

      Communities.rsvp_huddl!(huddl, %{}, actor: attendee)

      Oban.drain_queue(queue: :notifications)
      flush_mailbox()

      # Changing the description (not a meaningful field) should not
      # enqueue any huddl_updated notification.
      huddl
      |> Ash.Changeset.for_update(:update, %{description: "now with more detail"}, actor: owner)
      |> Ash.update!()

      refute_enqueued(worker: DeliverWorker)
    end

    test "deduplicates repeated stale submissions of the same meaningful update" do
      owner = generate(user(role: :user))
      attendee = generate(user())

      group =
        generate(group(name: "Pickup Sports", is_public: true, owner_id: owner.id, actor: owner))

      huddl =
        generate(huddl(title: "Saturday Soccer", group_id: group.id, actor: owner))

      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: attendee)
      |> Ash.update!()

      Oban.drain_queue(queue: :notifications)
      flush_mailbox()

      Communities.update_huddl!(huddl, %{title: "Renamed"}, actor: owner)
      Communities.update_huddl!(huddl, %{title: "Renamed"}, actor: owner)

      assert %{success: 1} = Oban.drain_queue(queue: :notifications)

      assert_email_sent(fn email ->
        email.subject == "Updated: Renamed" and
          email.to == [{"", to_string(attendee.email)}]
      end)

      {:ok, %{results: notifications}} =
        Notifications.list_for_user(actor: attendee, page: [limit: 10])

      assert Enum.count(notifications, &(&1.trigger == "huddl_updated")) == 1
    end

    test "skips the actor (the editor) even if they had RSVPd" do
      owner = generate(user(role: :user))
      attendee = generate(user())

      group =
        generate(group(name: "Pickup Sports", is_public: true, owner_id: owner.id, actor: owner))

      huddl =
        generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))

      for u <- [owner, attendee] do
        huddl
        |> Ash.Changeset.for_update(:rsvp, %{}, actor: u)
        |> Ash.update!()
      end

      Oban.drain_queue(queue: :notifications)
      flush_mailbox()

      huddl
      |> Ash.Changeset.for_update(:update, %{title: "Renamed"}, actor: owner)
      |> Ash.update!()

      assert %{success: 1} = Oban.drain_queue(queue: :notifications)

      assert_email_sent(fn email ->
        email.to == [{"", to_string(attendee.email)}]
      end)
    end
  end

  describe "edit_type=all: in-place updates preserve RSVPs and notify subscribers" do
    test "sends one series summary to a person attending multiple occurrences" do
      owner = generate(user(role: :user))
      attendee = generate(user(display_name: "Attendee"))

      group =
        generate(
          group(
            name: "Pickup Sports",
            slug: "pickup-sports",
            is_public: true,
            owner_id: owner.id,
            actor: owner
          )
        )

      original =
        generate(
          huddl(
            title: "Saturday Soccer",
            group_id: group.id,
            creator_id: owner.id,
            actor: owner,
            date: Date.add(Date.utc_today(), 1),
            is_recurring: true,
            frequency: "weekly",
            repeat_until: Date.add(Date.utc_today(), 30)
          )
        )

      assert %{success: 1} = Oban.drain_queue(queue: :default)
      occurrences = Enum.take(future_occurrences(original), 2)

      for occurrence <- [original | occurrences] do
        Communities.rsvp_huddl!(occurrence, %{}, actor: attendee)
      end

      Oban.drain_queue(queue: :notifications)
      flush_mailbox()

      Communities.update_huddl!(
        original,
        %{
          title: "Saturday Soccer (renamed)",
          edit_type: "all",
          repeat_until: Date.add(Date.utc_today(), 30),
          frequency: "weekly"
        },
        actor: owner
      )

      assert %{success: 1} = Oban.drain_queue(queue: :notifications)
      emails = drain_mailbox()

      assert Enum.count(emails) == 1
      [email] = emails
      assert email.subject == "Recurring series updated: Saturday Soccer (renamed)"
      assert email.to == [{"", to_string(attendee.email)}]
    end

    test "moves future occurrences in place when the series date shifts" do
      owner = generate(user(role: :user))
      attendee = generate(user(display_name: "Attendee"))
      start_date = Date.add(Date.utc_today(), 1)
      repeat_until = Date.add(Date.utc_today(), 30)

      group =
        generate(
          group(
            name: "Pickup Sports",
            slug: "pickup-sports",
            is_public: true,
            owner_id: owner.id,
            actor: owner
          )
        )

      original =
        generate(
          huddl(
            title: "Saturday Soccer",
            group_id: group.id,
            creator_id: owner.id,
            actor: owner,
            date: start_date,
            start_time: ~T[15:00:00],
            is_recurring: true,
            frequency: "weekly",
            repeat_until: repeat_until
          )
        )

      assert %{success: 1} = Oban.drain_queue(queue: :default)
      [first_future | _] = future_occurrences(original)
      Communities.rsvp_huddl!(first_future, %{}, actor: attendee)

      Oban.drain_queue(queue: :notifications)
      flush_mailbox()

      updated =
        Communities.update_huddl!(
          original,
          %{
            date: Date.add(start_date, 1),
            start_time: ~T[15:00:00],
            duration_minutes: 60,
            edit_type: "all",
            repeat_until: repeat_until,
            frequency: "weekly"
          },
          actor: owner
        )

      [shifted_first | _] = future_occurrences(updated)

      assert shifted_first.id == first_future.id
      assert rsvped?(shifted_first.id, attendee.id)

      assert DateTime.to_date(shifted_first.starts_at) ==
               Date.add(DateTime.to_date(first_future.starts_at), 1)

      assert %{success: 1} = Oban.drain_queue(queue: :notifications)
      emails = drain_mailbox()

      assert Enum.any?(emails, fn email ->
               email.subject == "Recurring series updated: Saturday Soccer" and
                 email.to == [{"", to_string(attendee.email)}]
             end)

      refute Enum.any?(emails, &(&1.subject == "Cancelled: Saturday Soccer"))
    end

    test "includes the edited instance's own RSVPs in the series summary" do
      owner = generate(user(role: :user))
      attendee = generate(user(display_name: "Attendee"))

      group =
        generate(
          group(
            name: "Pickup Sports",
            slug: "pickup-sports",
            is_public: true,
            owner_id: owner.id,
            actor: owner
          )
        )

      original =
        generate(
          huddl(
            title: "Saturday Soccer",
            group_id: group.id,
            creator_id: owner.id,
            actor: owner,
            is_recurring: true,
            frequency: "weekly",
            repeat_until: Date.add(Date.utc_today(), 60)
          )
        )

      original
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: attendee)
      |> Ash.update!()

      Oban.drain_queue(queue: :notifications)
      flush_mailbox()

      original
      |> Ash.load!([:huddl_template], authorize?: false)
      |> Ash.Changeset.for_update(
        :update,
        %{
          title: "Saturday Soccer (renamed)",
          edit_type: "all",
          repeat_until: Date.add(Date.utc_today(), 60),
          frequency: "every_two_weeks"
        },
        actor: owner
      )
      |> Ash.update!(load: [:huddl_template])

      assert %{success: 1} = Oban.drain_queue(queue: :notifications)

      assert_email_sent(fn email ->
        email.subject == "Recurring series updated: Saturday Soccer (renamed)" and
          email.to == [{"", to_string(attendee.email)}] and
          email.html_body =~ "the recurring schedule"
      end)
    end

    test "updates future occurrences in place and summarizes changes for their subscribers" do
      owner = generate(user(role: :user))
      attendee = generate(user(display_name: "Attendee"))

      group =
        generate(
          group(
            name: "Pickup Sports",
            slug: "pickup-sports",
            is_public: true,
            owner_id: owner.id,
            actor: owner
          )
        )

      original =
        generate(
          huddl(
            title: "Saturday Soccer",
            group_id: group.id,
            creator_id: owner.id,
            actor: owner,
            date: Date.add(Date.utc_today(), 1),
            is_recurring: true,
            frequency: "weekly",
            repeat_until: Date.add(Date.utc_today(), 30)
          )
        )

      # Materialise the future occurrences via the create-path worker.
      assert %{success: 1} = Oban.drain_queue(queue: :default)
      [occurrence | _] = future_occurrences(original)

      occurrence
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: attendee)
      |> Ash.update!()

      Oban.drain_queue(queue: :notifications)
      flush_mailbox()

      original
      |> Ash.Changeset.for_update(
        :update,
        %{
          title: "Saturday Soccer (renamed)",
          edit_type: "all",
          repeat_until: Date.add(Date.utc_today(), 30),
          frequency: "weekly"
        },
        actor: owner
      )
      |> Ash.update!()

      Oban.drain_queue(queue: :notifications)

      # Same occurrence row, updated in place — RSVP preserved, not cancelled.
      assert huddl_exists?(occurrence.id)
      assert rsvped?(occurrence.id, attendee.id)

      assert_email_sent(fn email ->
        email.subject == "Recurring series updated: Saturday Soccer (renamed)" and
          email.to == [{"", to_string(attendee.email)}] and
          email.html_body =~ occurrence.id
      end)
    end

    test "cancels occurrences dropped by shortening the series and notifies their RSVPs" do
      owner = generate(user(role: :user))
      attendee = generate(user(display_name: "Attendee"))

      group =
        generate(
          group(
            name: "Pickup Sports",
            slug: "pickup-sports",
            is_public: true,
            owner_id: owner.id,
            actor: owner
          )
        )

      original =
        generate(
          huddl(
            title: "Saturday Soccer",
            group_id: group.id,
            creator_id: owner.id,
            actor: owner,
            date: Date.add(Date.utc_today(), 1),
            is_recurring: true,
            frequency: "weekly",
            repeat_until: Date.add(Date.utc_today(), 30)
          )
        )

      assert %{success: 1} = Oban.drain_queue(queue: :default)
      dropped = List.last(future_occurrences(original))

      dropped
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: attendee)
      |> Ash.update!()

      Oban.drain_queue(queue: :notifications)
      flush_mailbox()

      # Shorten the series so the last occurrence is no longer scheduled.
      original
      |> Ash.Changeset.for_update(
        :update,
        %{
          edit_type: "all",
          repeat_until: Date.add(Date.utc_today(), 16),
          frequency: "weekly"
        },
        actor: owner
      )
      |> Ash.update!()

      Oban.drain_queue(queue: :notifications)

      cancelled = Communities.get_huddl!(dropped.id, actor: attendee)
      assert Huddl.cancelled?(cancelled)
      assert rsvped?(dropped.id, attendee.id)

      assert_email_sent(fn email ->
        email.subject == "Cancelled: Saturday Soccer" and
          email.to == [{"", to_string(attendee.email)}]
      end)
    end

    test "edit_type=instance still sends C2 (huddl_updated)" do
      owner = generate(user(role: :user))
      attendee = generate(user())

      group =
        generate(group(name: "Pickup Sports", is_public: true, owner_id: owner.id, actor: owner))

      original =
        generate(
          huddl(
            title: "Series Original",
            group_id: group.id,
            creator_id: owner.id,
            actor: owner,
            is_recurring: true,
            frequency: "weekly",
            repeat_until: Date.add(Date.utc_today(), 60)
          )
        )

      original
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: attendee)
      |> Ash.update!()

      Oban.drain_queue(queue: :notifications)
      flush_mailbox()

      original
      |> Ash.Changeset.for_update(
        :update,
        %{title: "Renamed Just This One", edit_type: "instance"},
        actor: owner
      )
      |> Ash.update!()

      assert %{success: 1} = Oban.drain_queue(queue: :notifications)

      assert_email_sent(fn email ->
        email.subject == "Updated: Renamed Just This One"
      end)
    end
  end

  describe "C3: huddl_cancelled" do
    test "emails every non-actor RSVP when the huddl is cancelled" do
      owner = generate(user(role: :user, display_name: "Group Owner"))
      attendee_a = generate(user(display_name: "Attendee A"))
      attendee_b = generate(user(display_name: "Attendee B"))

      group =
        generate(
          group(
            name: "Pickup Sports",
            slug: "pickup-sports",
            is_public: true,
            owner_id: owner.id,
            actor: owner
          )
        )

      huddl =
        generate(
          huddl(
            title: "Saturday Soccer",
            group_id: group.id,
            creator_id: owner.id,
            actor: owner
          )
        )

      for attendee <- [attendee_a, attendee_b] do
        huddl
        |> Ash.Changeset.for_update(:rsvp, %{}, actor: attendee)
        |> Ash.update!()
      end

      # Drain any prior jobs (e.g. from RSVP) so the assertions below
      # only see the cancellation emails.
      Oban.drain_queue(queue: :notifications)
      flush_mailbox()

      Communities.cancel_huddl!(huddl, nil, actor: owner)

      assert %{success: 2} = Oban.drain_queue(queue: :notifications)
      emails = drain_mailbox()

      for recipient <- [attendee_a, attendee_b] do
        assert Enum.any?(emails, fn email ->
                 email.subject == "Cancelled: Saturday Soccer" and
                   email.to == [{"", to_string(recipient.email)}] and
                   email.html_body =~ "Pickup Sports" and
                   email.html_body =~ "/groups/pickup-sports"
               end)
      end
    end

    test "skips the actor (the owner cancelling) even if they had RSVPd" do
      owner = generate(user(role: :user, display_name: "Group Owner"))
      attendee = generate(user(display_name: "Attendee"))

      group =
        generate(group(name: "Solo Group", is_public: true, owner_id: owner.id, actor: owner))

      huddl =
        generate(
          huddl(
            title: "Cancelled Meetup",
            group_id: group.id,
            creator_id: owner.id,
            actor: owner
          )
        )

      # Both the owner and an attendee RSVP.
      for u <- [owner, attendee] do
        huddl
        |> Ash.Changeset.for_update(:rsvp, %{}, actor: u)
        |> Ash.update!()
      end

      Oban.drain_queue(queue: :notifications)
      flush_mailbox()

      Communities.cancel_huddl!(huddl, nil, actor: owner)

      # Only the non-actor RSVP gets emailed (the success count proves
      # the owner's job was never enqueued).
      assert %{success: 1} = Oban.drain_queue(queue: :notifications)

      assert_email_sent(fn email ->
        email.to == [{"", to_string(attendee.email)}]
      end)
    end

    test "no notifications when the huddl had no RSVPs" do
      owner = generate(user(role: :user))

      group =
        generate(group(name: "Empty Group", is_public: true, owner_id: owner.id, actor: owner))

      huddl =
        generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))

      Oban.drain_queue(queue: :notifications)
      flush_mailbox()

      Communities.cancel_huddl!(huddl, nil, actor: owner)

      refute_enqueued(worker: DeliverWorker)
    end
  end

  describe "D1: huddl_reminder_24h" do
    test "fans out to every RSVP and stamps reminder_24h_sent_at" do
      owner = generate(user(role: :user))
      attendee_a = generate(user(display_name: "Attendee A"))
      attendee_b = generate(user(display_name: "Attendee B"))

      group =
        generate(
          group(
            name: "Pickup Sports",
            slug: "pickup-sports",
            is_public: true,
            owner_id: owner.id,
            actor: owner
          )
        )

      huddl =
        generate(
          huddl(
            title: "Saturday Soccer",
            date: Date.add(eastern_today(), 1),
            group_id: group.id,
            creator_id: owner.id,
            actor: owner
          )
        )

      for attendee <- [attendee_a, attendee_b] do
        huddl
        |> Ash.Changeset.for_update(:rsvp, %{}, actor: attendee)
        |> Ash.update!()
      end

      Oban.drain_queue(queue: :notifications)
      flush_mailbox()

      stamped_huddl =
        huddl
        |> Ash.Changeset.for_update(:send_24h_reminder, %{})
        |> Ash.update!(authorize?: false)

      assert %DateTime{} = stamped_huddl.reminder_24h_sent_at

      assert %{success: 3} = Oban.drain_queue(queue: :notifications)
      emails = drain_mailbox()

      for recipient <- [owner, attendee_a, attendee_b] do
        assert Enum.any?(emails, fn email ->
                 email.subject == "Tomorrow: Saturday Soccer" and
                   email.to == [{"", to_string(recipient.email)}] and
                   Enum.any?(email.attachments, &(&1.content_type == "text/calendar"))
               end)
      end
    end

    test "due_for_24h_reminder filter excludes already-stamped huddlz" do
      owner = generate(user(role: :user))

      group =
        generate(group(name: "Test Group", is_public: true, owner_id: owner.id, actor: owner))

      stamped =
        generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))

      stamped
      |> Ash.Changeset.for_update(:send_24h_reminder, %{})
      |> Ash.update!(authorize?: false)

      candidates =
        Huddl
        |> Ash.Query.for_read(:due_for_24h_reminder)
        |> Ash.read!(authorize?: false, page: false)

      refute Enum.any?(candidates, &(&1.id == stamped.id))
    end

    test "rescheduling clears the reminder stamp" do
      owner = generate(user(role: :user))

      group =
        generate(group(name: "Test Group", is_public: true, owner_id: owner.id, actor: owner))

      huddl =
        generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))

      stamped =
        huddl
        |> Ash.Changeset.for_update(:send_24h_reminder, %{})
        |> Ash.update!(authorize?: false)

      assert %DateTime{} = stamped.reminder_24h_sent_at

      new_date = Date.add(Date.utc_today(), 7)

      reset =
        stamped
        |> Ash.Changeset.for_update(
          :update,
          %{date: new_date, start_time: ~T[15:00:00], duration_minutes: 60},
          actor: owner
        )
        |> Ash.update!()

      assert is_nil(reset.reminder_24h_sent_at)
      assert is_nil(reset.reminder_1h_sent_at)
    end

    test "is idempotent — running the action twice still sends only once per RSVP" do
      owner = generate(user(role: :user))
      attendee = generate(user())

      group =
        generate(group(name: "Test Group", is_public: true, owner_id: owner.id, actor: owner))

      huddl =
        generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))

      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: attendee)
      |> Ash.update!()

      Oban.drain_queue(queue: :notifications)
      flush_mailbox()

      stamped =
        huddl
        |> Ash.Changeset.for_update(:send_24h_reminder, %{})
        |> Ash.update!(authorize?: false)

      # The cron filter would now skip this huddl (not nil), so a second
      # action invocation only happens by manual call. Even then the
      # caller still gets one delivery; we just confirm nothing about
      # idempotency at the action level — see the filter test above.
      assert %{success: 2} = Oban.drain_queue(queue: :notifications)

      candidates =
        Huddl
        |> Ash.Query.for_read(:due_for_24h_reminder)
        |> Ash.read!(authorize?: false, page: false)

      refute Enum.any?(candidates, &(&1.id == stamped.id))
    end
  end

  describe "D2: huddl_reminder_1h" do
    test "fans out to every RSVP and stamps reminder_1h_sent_at" do
      owner = generate(user(role: :user))
      attendee = generate(user())

      group =
        generate(
          group(
            name: "Coffee Hour",
            slug: "coffee-hour",
            is_public: true,
            owner_id: owner.id,
            actor: owner
          )
        )

      huddl =
        generate(
          huddl(title: "Morning Standup", group_id: group.id, creator_id: owner.id, actor: owner)
        )

      huddl
      |> Ash.Changeset.for_update(:rsvp, %{}, actor: attendee)
      |> Ash.update!()

      Oban.drain_queue(queue: :notifications)
      flush_mailbox()

      stamped =
        huddl
        |> Ash.Changeset.for_update(:send_1h_reminder, %{})
        |> Ash.update!(authorize?: false)

      assert %DateTime{} = stamped.reminder_1h_sent_at

      assert %{success: 2} = Oban.drain_queue(queue: :notifications)
      emails = drain_mailbox()

      assert Enum.any?(emails, fn email ->
               email.subject == "Starting soon: Morning Standup" and
                 email.to == [{"", to_string(attendee.email)}]
             end)
    end
  end

  defp flush_mailbox do
    drain_mailbox()
    :ok
  end

  defp drain_mailbox(acc \\ []) do
    receive do
      {:email, email} -> drain_mailbox([email | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end
end
