defmodule Huddlz.Accounts.HeldWordsNoticeTest do
  # The queue that fails is set for the whole application.
  use Huddlz.DataCase, async: false

  import Huddlz.Generator
  import Huddlz.Test.Helpers.RulesCheck

  alias Huddlz.Accounts
  alias Huddlz.Communities
  alias Huddlz.Notifications

  defmodule FailingQueue do
    @behaviour Huddlz.Notifications.Queue

    @impl true
    def enqueue(_args), do: {:error, :queue_unavailable}
  end

  test "words are held when administrators can't be told, and they hear of it later" do
    queue = Application.fetch_env!(:huddlz, :notification_queue)
    on_exit(fn -> Application.put_env(:huddlz, :notification_queue, queue) end)

    admin = generate(user(role: :admin))
    owner = agreed(generate(user()))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    huddl = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))
    check_says("danger", "a threat", "I know where you park")

    Application.put_env(:huddlz, :notification_queue, FailingQueue)

    assert {:error, _held} =
             Communities.send_huddl_update(huddl.id, "I know where you park", actor: owner)

    assert [%{held_words: "I know where you park"}] =
             Accounts.list_account_reports!(false, actor: admin)

    assert %{failure: 1} = Oban.drain_queue(queue: :notifications)
    assert told(admin) == []

    Application.put_env(:huddlz, :notification_queue, queue)
    Oban.drain_queue(queue: :notifications, with_scheduled: true)
    assert [_once] = told(admin)
  end

  defp told(person) do
    for %{trigger: "words_held"} = notice <-
          Notifications.list_for_user!(actor: person, page: false),
        do: notice
  end
end
