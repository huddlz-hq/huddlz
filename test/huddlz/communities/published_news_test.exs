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
end
