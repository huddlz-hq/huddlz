defmodule Huddlz.Notifications.PushWorkerTest do
  use Huddlz.DataCase, async: true
  use Oban.Testing, repo: Huddlz.Repo

  import ExUnit.CaptureLog
  import Huddlz.Test.Helpers.Authentication, only: [with_session: 1]
  import Huddlz.Test.Meanwhile

  alias Huddlz.Accounts
  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Apns
  alias Huddlz.Notifications.PushDevice
  alias Huddlz.Notifications.PushWorker
  alias Huddlz.Test.Helpers.HuddlTime

  setup do
    user = generate(user())
    {:ok, user: user, phone: register(user, "aaaa")}
  end

  describe "queueing" do
    test "each phone gets its own job", %{user: user} do
      register(user, "bbbb")
      Notifications.deliver(user, :group_role_changed, %{"group_name" => "Players"})
      find_phones()

      assert [_, _] = all_enqueued(worker: PushWorker, queue: :push)
    end

    test "people without a phone cost no job" do
      Notifications.deliver(generate(user()), :group_role_changed, %{})
      find_phones()
      refute_enqueued(worker: PushWorker)
    end

    test "what is email only never reaches a phone", %{user: user} do
      Notifications.deliver(user, :password_changed, %{})
      Notifications.deliver(user, :email_changed, %{})

      assert [_, _] = all_enqueued(queue: :notifications)
      refute_enqueued(queue: :push)
    end

    test "a notification to many people reaches each one's phone", %{user: user} do
      other = generate(user())
      register(other, "bbbb")
      phoneless = generate(user())

      :ok =
        Notifications.deliver_many([user.id, other.id, phoneless.id], :group_archived, %{
          "group_name" => "Players"
        })

      find_phones()

      assert [worker: PushWorker]
             |> all_enqueued()
             |> Enum.map(& &1.args["user_id"])
             |> Enum.sort() ==
               Enum.sort([user.id, other.id])
    end

    test "an inbox-only notification stays off the phone", %{user: user} do
      Huddlz.Repo.transaction(fn ->
        :ok =
          Notifications.deliver_in_transaction(user, :group_role_changed, %{}, email?: false)
      end)

      refute_enqueued(queue: :push)

      Huddlz.Repo.transaction(fn ->
        :ok = Notifications.deliver_in_transaction(user, :group_role_changed, %{})
      end)

      find_phones()
      assert [_] = all_enqueued(worker: PushWorker)
    end
  end

  describe "sending" do
    test "a person who has not confirmed an email address still gets pushes" do
      user = generate(user(confirmed_at: nil))
      register(user, "cccc")
      answer(200)

      Notifications.deliver(user, :group_member_joined, %{
        "joiner_display_name" => "Theo",
        "group_name" => "Players"
      })

      find_phones()
      assert %{success: 1} = Oban.drain_queue(queue: :push)
      assert_received :asked_apple
    end

    test "the choice is read when the push goes out, not when it was queued", %{user: user} do
      answer(200)
      Notifications.deliver(user, :group_member_joined, %{"group_name" => "Players"})
      find_phones()
      Accounts.update_push_preferences!(user, %{"group_member_joined" => false}, actor: user)

      assert %{success: 1} = Oban.drain_queue(queue: :push)
      refute_received :asked_apple
    end

    test "a phone that moved to someone else shows nothing meant for its last owner", %{
      user: user
    } do
      answer(200)
      Notifications.deliver(user, :group_role_changed, %{})
      find_phones()
      register(generate(user()), "aaaa")

      assert %{cancelled: 1} = Oban.drain_queue(queue: :push)
      refute_received :asked_apple
    end

    test "a phone that moves while its push is being prepared shows nothing", %{user: user} do
      answer(200)
      next_owner = generate(user())
      Notifications.deliver(user, :group_role_changed, %{})
      find_phones()
      right_after_reading("users", fn -> register(next_owner, "aaaa") end)

      assert %{cancelled: 1} = Oban.drain_queue(queue: :push)
      assert_received {:happened_after_reading, "users"}
      refute_received :asked_apple
    end

    test "a phone Apple says is gone is forgotten", %{user: user, phone: phone} do
      answer(410, %{reason: "Unregistered", timestamp: unix_ms(DateTime.utc_now())})
      Notifications.deliver(user, :group_role_changed, %{})
      find_phones()

      assert %{cancelled: 1} = Oban.drain_queue(queue: :push)
      assert {:error, _} = Ash.get(PushDevice, phone.id, authorize?: false)
    end

    test "a phone that registered again since is kept", %{user: user, phone: phone} do
      before = DateTime.add(phone.registered_at, -1, :hour)
      answer(410, %{reason: "Unregistered", timestamp: unix_ms(before)})
      Notifications.deliver(user, :group_role_changed, %{})
      find_phones()

      assert %{cancelled: 1} = Oban.drain_queue(queue: :push)
      assert Ash.get!(PushDevice, phone.id, authorize?: false)
    end

    test "trouble at Apple is retried when Apple asks for it, and a broken connection soon", %{
      user: user
    } do
      answer(503, %{reason: "ServiceUnavailable"})
      Notifications.deliver(user, :group_role_changed, %{"n" => 1})
      find_phones()
      assert %{failure: 1} = Oban.drain_queue(queue: :push)
      assert retry_in_minutes(1) >= 14

      Req.Test.stub(Apns, &Req.Test.transport_error(&1, :closed))
      Notifications.deliver(user, :group_role_changed, %{"n" => 2})
      find_phones()
      assert %{failure: 1} = Oban.drain_queue(queue: :push)
      assert retry_in_minutes(2) < 1
    end

    test "a refusal is not retried", %{user: user} do
      answer(400, %{reason: "BadTopic"})
      Notifications.deliver(user, :group_role_changed, %{})
      find_phones()

      log = capture_log(fn -> assert %{cancelled: 1} = Oban.drain_queue(queue: :push) end)
      assert log =~ "BadTopic"
      refute log =~ "aaaa"
    end
  end

  describe "a reminder held up on its way" do
    setup [:watch_phones, :board_games]

    setup %{huddl: huddl, user: user} do
      Communities.rsvp_huddl!(huddl, actor: user)
      huddl = HuddlTime.arrive(huddl, 60)
      Huddlz.ObanTriggers.run!(Huddl, :send_reminders)

      {:ok, huddl: huddl}
    end

    test "still goes out when nothing has changed", %{user: user} do
      assert shown() == ["Starting soon: Board Games"]
      assert "Starting soon: Board Games" in emailed(user)
    end

    test "is dropped when the huddl is called off", %{user: user} = context do
      Communities.cancel_huddl!(context.huddl, nil, actor: context.organizer)

      assert shown() == ["Cancelled: Board Games"]
      refute "Starting soon: Board Games" in emailed(user)
    end

    test "is dropped when the huddl moves", %{huddl: huddl, user: user} do
      starting_in(huddl, 7 * 24 * 60)

      assert shown() == []
      refute "Starting soon: Board Games" in emailed(user)
    end

    test "is dropped once the huddl has started", %{huddl: huddl, user: user} do
      starting_in(huddl, -1)

      assert shown() == []
      refute "Starting soon: Board Games" in emailed(user)
    end

    test "is dropped when the person is no longer going", %{huddl: huddl, user: user} do
      Communities.cancel_rsvp_huddl!(huddl, actor: user)

      assert shown() == []
      refute "Starting soon: Board Games" in emailed(user)
    end
  end

  describe "news of a huddl held up on its way" do
    setup [:watch_phones, :board_games]

    test "a spot from the waitlist is still announced while the person has it", context do
      promoted_from_waitlist(context)

      assert shown() == ["You're in: Board Games"]
      assert "You're in: Board Games" in emailed(context.user)
    end

    test "a spot from the waitlist is not announced once the huddl is called off", context do
      promoted_from_waitlist(context)
      Communities.cancel_huddl!(context.huddl, nil, actor: context.organizer)

      assert shown() == ["Cancelled: Board Games"]
      refute "You're in: Board Games" in emailed(context.user)
    end

    test "a spot from the waitlist is not announced once the person gives it up", context do
      promoted_from_waitlist(context)
      Communities.cancel_rsvp_huddl!(context.huddl, actor: context.user)

      assert shown() == []
      refute "You're in: Board Games" in emailed(context.user)
    end

    test "a spot from the waitlist is not announced once the huddl is over", context do
      promoted_from_waitlist(context)
      starting_in(context.huddl, -120)

      assert shown() == []
      refute "You're in: Board Games" in emailed(context.user)
    end

    test "a new or changed huddl is not announced once it is called off", context do
      %{user: user, organizer: organizer, huddl: huddl} = context
      Communities.rsvp_huddl!(huddl, actor: user)
      Notifications.deliver(user, :huddl_new, news(context))
      Notifications.deliver(user, :huddl_updated, news(context))
      Communities.cancel_huddl!(huddl, nil, actor: organizer)

      assert shown() == ["Cancelled: Board Games"]
      assert [_only_the_cancellation] = emailed(user)
    end
  end

  defp watch_phones(_context) do
    test = self()

    Req.Test.stub(Apns, fn conn ->
      %{"aps" => %{"alert" => alert}} = conn |> Req.Test.raw_body() |> Jason.decode!()
      send(test, {:shown, alert["title"]})
      Plug.Conn.send_resp(conn, 200, "")
    end)

    :ok
  end

  # The organizer has one of the two spots.
  defp board_games(_context) do
    organizer = generate(user())
    group = generate(group(owner_id: organizer.id, is_public: true, actor: organizer))

    huddl =
      generate(
        huddl(group_id: group.id, title: "Board Games", max_attendees: 2, actor: organizer)
      )

    {:ok, huddl: huddl, group: group, organizer: organizer}
  end

  defp promoted_from_waitlist(%{huddl: huddl, user: user}) do
    first = generate(user())
    Communities.rsvp_huddl!(huddl, actor: first)
    Communities.join_waitlist_huddl!(huddl, actor: user)
    Communities.cancel_rsvp_huddl!(huddl, actor: first)
  end

  defp news(%{huddl: huddl, group: group}) do
    %{
      "huddl_id" => huddl.id,
      "huddl_title" => "Board Games",
      "starts_at_iso" => DateTime.to_iso8601(huddl.starts_at),
      "ends_at_iso" => DateTime.to_iso8601(huddl.ends_at),
      "time_zone" => huddl.time_zone,
      "group_name" => to_string(group.name),
      "group_slug" => to_string(group.slug),
      "changed_fields" => ["description"]
    }
  end

  defp starting_in(huddl, minutes) do
    starts_at = DateTime.add(DateTime.utc_now(), minutes, :minute)

    Huddl
    |> Ash.get!(huddl.id, authorize?: false)
    |> Ash.Seed.update!(%{starts_at: starts_at, ends_at: DateTime.add(starts_at, 1, :hour)})
  end

  defp shown do
    Oban.drain_queue(queue: :push, with_recursion: true)
    received(fn -> receive(do: ({:shown, title} -> title), after: (0 -> nil)) end)
  end

  # The organizer is going too, so only this person's mail counts.
  defp emailed(user) do
    Oban.drain_queue(queue: :notifications)

    for %{to: [{_name, to}], subject: subject} <-
          received(fn -> receive(do: ({:email, email} -> email), after: (0 -> nil)) end),
        to == to_string(user.email),
        do: subject
  end

  defp received(next), do: next |> Stream.repeatedly() |> Enum.take_while(& &1)

  # The jobs that look up each person's phones, without the pushes they queue.
  defp find_phones, do: Oban.drain_queue(queue: :push)

  defp retry_in_minutes(n) do
    [job] =
      Enum.filter(
        Huddlz.Repo.all(Oban.Job),
        &(&1.state == "retryable" and &1.args["payload"] == %{"n" => n})
      )

    DateTime.diff(job.scheduled_at, DateTime.utc_now(), :minute)
  end

  defp register(user, token),
    do:
      Notifications.register_push_device!(%{platform: :ios, token: token},
        actor: with_session(user)
      )

  defp unix_ms(datetime), do: DateTime.to_unix(datetime, :millisecond)

  defp answer(status, body \\ %{}) do
    test = self()

    Req.Test.stub(Apns, fn conn ->
      send(test, :asked_apple)
      Plug.Conn.send_resp(conn, status, Jason.encode!(body))
    end)
  end
end
