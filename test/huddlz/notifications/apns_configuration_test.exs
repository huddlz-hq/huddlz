defmodule Huddlz.Notifications.ApnsConfigurationTest do
  # Changes the server's own Apple settings, so nothing may run beside it.
  use Huddlz.DataCase, async: false
  use Oban.Testing, repo: Huddlz.Repo

  import ExUnit.CaptureLog
  import Huddlz.Test.Helpers.Authentication, only: [with_session: 1]

  alias Huddlz.Notifications
  alias Huddlz.Notifications.Apns
  alias Huddlz.Notifications.Apns.ProviderToken
  alias Huddlz.Notifications.PushWorker

  setup do
    original = Application.fetch_env!(:huddlz, :apns)
    forget_token()

    on_exit(fn ->
      Application.put_env(:huddlz, :apns, original)
      forget_token()
    end)

    {:ok, original: original}
  end

  test "a server without an Apple key queues no pushes and still queues the email", context do
    user = with_session(generate(user()))

    Notifications.register_push_device!(%{platform: :ios, token: "abc123"}, actor: user)

    for missing <- [:key_id, :team_id, :private_key], value <- [nil, " "] do
      Application.put_env(:huddlz, :apns, Keyword.put(context.original, missing, value))

      refute Apns.configured?()

      assert {:ok, _} =
               Notifications.deliver(user, :group_role_changed, %{"n" => "#{missing}#{value}"})
    end

    refute_enqueued(worker: PushWorker)
    assert length(all_enqueued(queue: :notifications)) == 6
  end

  test "a key pasted on one line works", %{original: original} do
    one_line = original |> Keyword.fetch!(:private_key) |> String.replace("\n", "\\n")
    Application.put_env(:huddlz, :apns, Keyword.put(original, :private_key, one_line))

    assert {:ok, _token} = ProviderToken.fetch()
  end

  test "a mistyped key is an error for the push, not a crash", %{original: original} do
    process = Process.whereis(ProviderToken)

    for bad <- ["not a key", "-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----"] do
      Application.put_env(:huddlz, :apns, Keyword.put(original, :private_key, bad))
      assert ProviderToken.fetch() == {:error, :invalid_signing_key}
    end

    assert Process.whereis(ProviderToken) == process
  end

  test "a mistyped key is an error in the log, not something to try again", %{original: original} do
    user = with_session(generate(user()))
    Notifications.register_push_device!(%{platform: :ios, token: "abc123"}, actor: user)
    Application.put_env(:huddlz, :apns, Keyword.put(original, :private_key, "not a key"))
    Notifications.deliver(user, :group_role_changed, %{})
    assert %{success: 1} = Oban.drain_queue(queue: :push)

    log =
      capture_log([level: :error], fn ->
        assert %{cancelled: 1} = Oban.drain_queue(queue: :push)
      end)

    assert log =~ "invalid_signing_key"
    refute log =~ "not a key"
  end

  # Jobs already waiting run as soon as Oban starts, and go on finishing while
  # the server shuts down.
  test "the signing process is there for as long as jobs run" do
    started =
      Huddlz.Supervisor |> Supervisor.which_children() |> Enum.reverse() |> Enum.map(&elem(&1, 0))

    assert Enum.find_index(started, &(&1 == ProviderToken)) <
             Enum.find_index(started, &(&1 == Oban))
  end

  test "pushes share one token until Apple says it is too old" do
    {:ok, token} = ProviderToken.fetch()
    assert ProviderToken.fetch() == {:ok, token}

    # Someone already renewed: an old refusal must not cost another token.
    ProviderToken.expire("an earlier token")
    assert ProviderToken.fetch() == {:ok, token}

    ProviderToken.expire(token)
    assert {:ok, renewed} = ProviderToken.fetch()
    assert renewed != token
  end

  defp forget_token do
    :sys.replace_state(ProviderToken, fn _ -> nil end)
  end
end
