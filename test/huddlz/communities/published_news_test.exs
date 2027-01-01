defmodule Huddlz.Communities.PublishedNewsTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Communities

  setup do
    owner = generate(user())
    Phoenix.PubSub.subscribe(Huddlz.PubSub, "huddl:published")
    %{owner: owner, group: generate(group(actor: owner))}
  end

  test "a draft is news once it is published", %{owner: owner, group: group} do
    %{id: id} = draft = generate(huddl(group_id: group.id, actor: owner, draft: true))
    refute_received {:huddl_changed, ^id}

    Communities.publish_huddl!(draft, actor: owner)
    assert_received {:huddl_changed, ^id}
  end

  test "a huddl published right away is news", %{owner: owner, group: group} do
    %{id: id} = generate(huddl(group_id: group.id, actor: owner))
    assert_received {:huddl_changed, ^id}
  end

  test "the later dates of a series are news once they are made", %{owner: owner, group: group} do
    first = Date.add(Date.utc_today(), 3)

    series = [
      date: first,
      is_recurring: true,
      frequency: "weekly",
      repeat_until: Date.add(first, 14)
    ]

    %{id: id} = generate(huddl([group_id: group.id, actor: owner] ++ series))
    assert_received {:huddl_changed, ^id}

    Oban.drain_queue(queue: :default)
    assert_received {:huddl_changed, ^id}
  end
end
