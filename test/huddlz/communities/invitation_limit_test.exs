defmodule Huddlz.Communities.InvitationLimitTest do
  # Changes the rate limits and the notification queue for the whole app.
  use Huddlz.DataCase, async: false

  alias Huddlz.Communities

  defmodule FailingQueue do
    @behaviour Huddlz.Notifications.Queue

    @impl true
    def enqueue(_args), do: {:error, :queue_unavailable}
  end

  setup do
    Huddlz.RateLimitTestHelper.enable_rate_limiting()
    owner = generate(user())
    %{owner: owner, group: generate(group(actor: owner, is_public: false))}
  end

  test "an invitation that fails on its way out doesn't count", %{owner: owner, group: group} do
    for number <- 1..29, do: {:ok, _sent} = invite(group, "guest-#{number}@example.com", owner)
    member = generate(user())

    without_queue(fn ->
      assert {:error, _reason} = invite(group, member.email, owner)
    end)

    assert {:ok, _invitation} = invite(group, member.email, owner)
    assert {:error, error} = invite(group, "one-more@example.com", owner)
    assert Exception.message(error) =~ "You can invite or add 30 people a day."
  end

  defp invite(group, email, owner),
    do: Communities.invite_to_group_by_email(group.id, email, :member, actor: owner)

  defp without_queue(work) do
    queue = Application.fetch_env!(:huddlz, :notification_queue)
    on_exit(fn -> Application.put_env(:huddlz, :notification_queue, queue) end)
    Application.put_env(:huddlz, :notification_queue, FailingQueue)
    work.()
    Application.put_env(:huddlz, :notification_queue, queue)
  end
end
