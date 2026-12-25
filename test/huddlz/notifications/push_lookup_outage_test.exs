defmodule Huddlz.Notifications.PushLookupOutageTest do
  # Takes a whole table away, so nothing may run beside it.
  use Huddlz.DataCase, async: false
  use Oban.Testing, repo: Huddlz.Repo

  alias Huddlz.Notifications
  alias Huddlz.Repo

  test "trouble finding phones leaves the inbox, the email and what they are about alone" do
    user = generate(user())
    other = generate(user())
    Repo.query!("ALTER TABLE push_devices RENAME TO push_devices_away")

    assert {:ok, :cancelled} =
             Repo.transaction(fn ->
               {:ok, _job} = Notifications.deliver(user, :group_role_changed, %{})
               :ok = Notifications.deliver_many([user.id, other.id], :group_archived, %{})
               :cancelled
             end)

    assert length(all_enqueued(queue: :notifications)) == 3
    assert {:ok, 2} = Notifications.unread_count(user)
    assert {:ok, 1} = Notifications.unread_count(other)
  end
end
