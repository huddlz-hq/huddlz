defmodule Huddlz.Accounts.HeldWordsNoticeTest do
  # The queue that fails is set for the whole application.
  use Huddlz.DataCase, async: false

  import ExUnit.CaptureLog
  import Huddlz.Test.Helpers.RulesCheck

  alias Huddlz.Accounts
  alias Huddlz.Communities

  defmodule FailingQueue do
    @behaviour Huddlz.Notifications.Queue

    @impl true
    def enqueue(_args), do: {:error, :queue_unavailable}
  end

  test "words are held even when administrators can't be told" do
    queue = Application.fetch_env!(:huddlz, :notification_queue)
    on_exit(fn -> Application.put_env(:huddlz, :notification_queue, queue) end)

    admin = generate(user(role: :admin))
    owner = agreed(generate(user()))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    huddl = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))
    check_says("danger", "a threat", "I know where you park")

    send_it = fn ->
      Communities.send_huddl_update(huddl.id, "I know where you park", actor: owner)
    end

    Application.put_env(:huddlz, :notification_queue, FailingQueue)

    assert capture_log(fn -> assert {:error, _held} = send_it.() end) =~ "queue_unavailable"

    check_says("fine")
    assert {:error, _still_held} = send_it.()

    assert [%{held_words: "I know where you park"}] =
             Accounts.list_account_reports!(false, actor: admin)
  end
end
