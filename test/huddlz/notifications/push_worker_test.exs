defmodule Huddlz.Notifications.PushWorkerTest do
  use Huddlz.DataCase, async: true
  use Oban.Testing, repo: Huddlz.Repo

  import ExUnit.CaptureLog

  alias Huddlz.Accounts
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Apns
  alias Huddlz.Notifications.PushDevice
  alias Huddlz.Notifications.PushWorker

  setup do
    user = generate(user())
    {:ok, user: user, phone: register(user, "aaaa")}
  end

  describe "queueing" do
    test "each phone gets its own job", %{user: user} do
      register(user, "bbbb")
      Notifications.deliver(user, :group_role_changed, %{"group_name" => "Players"})

      assert [_, _] = all_enqueued(worker: PushWorker, queue: :push)
    end

    test "people without a phone cost no job" do
      Notifications.deliver(generate(user()), :group_role_changed, %{})
      refute_enqueued(worker: PushWorker)
    end

    test "what is email only never reaches a phone", %{user: user} do
      Notifications.deliver(user, :password_changed, %{})
      Notifications.deliver(user, :email_changed, %{})

      assert [_, _] = all_enqueued(queue: :notifications)
      refute_enqueued(worker: PushWorker)
    end

    test "a notification to many people reaches each one's phone", %{user: user} do
      other = generate(user())
      register(other, "bbbb")
      phoneless = generate(user())

      :ok =
        Notifications.deliver_many([user.id, other.id, phoneless.id], :group_archived, %{
          "group_name" => "Players"
        })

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

      refute_enqueued(worker: PushWorker)

      Huddlz.Repo.transaction(fn ->
        :ok = Notifications.deliver_in_transaction(user, :group_role_changed, %{})
      end)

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

      assert %{success: 1} = Oban.drain_queue(queue: :push)
      assert_received :asked_apple
    end

    test "the choice is read when the push goes out, not when it was queued", %{user: user} do
      answer(200)
      Notifications.deliver(user, :group_member_joined, %{"group_name" => "Players"})
      Accounts.update_push_preferences!(user, %{"group_member_joined" => false}, actor: user)

      assert %{success: 1} = Oban.drain_queue(queue: :push)
      refute_received :asked_apple
    end

    test "a phone that moved to someone else shows nothing meant for its last owner", %{
      user: user
    } do
      answer(200)
      Notifications.deliver(user, :group_role_changed, %{})
      register(generate(user()), "aaaa")

      assert %{cancelled: 1} = Oban.drain_queue(queue: :push)
      refute_received :asked_apple
    end

    test "a phone Apple says is gone is forgotten", %{user: user, phone: phone} do
      answer(410, %{reason: "Unregistered", timestamp: unix_ms(DateTime.utc_now())})
      Notifications.deliver(user, :group_role_changed, %{})

      assert %{cancelled: 1} = Oban.drain_queue(queue: :push)
      assert {:error, _} = Ash.get(PushDevice, phone.id, authorize?: false)
    end

    test "a phone that registered again since is kept", %{user: user, phone: phone} do
      before = DateTime.add(phone.registered_at, -1, :hour)
      answer(410, %{reason: "Unregistered", timestamp: unix_ms(before)})
      Notifications.deliver(user, :group_role_changed, %{})

      assert %{cancelled: 1} = Oban.drain_queue(queue: :push)
      assert Ash.get!(PushDevice, phone.id, authorize?: false)
    end

    test "trouble at Apple is retried, and a refusal is not", %{user: user} do
      answer(503, %{reason: "ServiceUnavailable"})
      Notifications.deliver(user, :group_role_changed, %{"n" => 1})
      assert %{failure: 1} = Oban.drain_queue(queue: :push)

      answer(400, %{reason: "BadTopic"})
      Notifications.deliver(user, :group_role_changed, %{"n" => 2})

      log = capture_log(fn -> assert %{cancelled: 1} = Oban.drain_queue(queue: :push) end)
      assert log =~ "BadTopic"
      refute log =~ "aaaa"
    end
  end

  defp register(user, token),
    do: Notifications.register_push_device!(%{platform: :ios, token: token}, actor: user)

  defp unix_ms(datetime), do: DateTime.to_unix(datetime, :millisecond)

  defp answer(status, body \\ %{}) do
    test = self()

    Req.Test.stub(Apns, fn conn ->
      send(test, :asked_apple)
      Plug.Conn.send_resp(conn, status, Jason.encode!(body))
    end)
  end
end
