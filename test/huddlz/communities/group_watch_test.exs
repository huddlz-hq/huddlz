defmodule Huddlz.Communities.GroupWatchTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Communities

  setup do
    owner = generate(user())
    group = generate(group(owner_id: owner.id, actor: owner))

    %{owner: owner, group: group, watcher: generate(user())}
  end

  test "a watch is the watcher's alone", %{owner: owner, group: group, watcher: watcher} do
    watch = Communities.watch_group!(group.id, actor: watcher)

    assert Communities.get_group_watch!(group.id, actor: owner, not_found_error?: false) == nil
    assert {:error, %Ash.Error.Forbidden{}} = Communities.unwatch_group(watch, actor: owner)
    assert [%{id: id}] = Communities.list_group_watches!(actor: watcher)
    assert id == watch.id
  end

  test "watching twice keeps one watch", %{group: group, watcher: watcher} do
    Communities.watch_group!(group.id, actor: watcher)
    Communities.watch_group!(group.id, actor: watcher)

    assert [_one] = Communities.list_group_watches!(actor: watcher)
  end

  test "two people can watch one group, and one stopping leaves the other's",
       %{group: group, watcher: watcher} do
    other = generate(user())
    watch = Communities.watch_group!(group.id, actor: watcher)
    Communities.watch_group!(group.id, actor: other)

    assert :ok = Communities.unwatch_group(watch, actor: watcher)
    assert [] = Communities.list_group_watches!(actor: watcher)
    assert [_watch] = Communities.list_group_watches!(actor: other)
  end

  test "only public, open groups can be watched", %{owner: owner, group: group, watcher: watcher} do
    private = generate(group(owner_id: owner.id, actor: owner, is_public: false))
    Communities.archive_group!(group, actor: owner)

    for id <- [private.id, group.id] do
      assert {:error, %Ash.Error.Forbidden{}} = Communities.watch_group(id, actor: watcher)
    end
  end

  test "a group that goes private leaves the list", %{
    owner: owner,
    group: group,
    watcher: watcher
  } do
    Communities.watch_group!(group.id, actor: watcher)

    group
    |> Ash.Changeset.for_update(:update_details, %{is_public: false}, actor: owner)
    |> Ash.update!()

    assert [] = Communities.list_group_watches!(actor: watcher)
  end

  test "an archived group leaves the list", %{owner: owner, group: group, watcher: watcher} do
    Communities.watch_group!(group.id, actor: watcher)
    Communities.archive_group!(group, actor: owner)

    assert [] = Communities.list_group_watches!(actor: watcher)
  end

  test "only huddlz the watcher could open count", %{owner: owner, group: group, watcher: watcher} do
    shown = [group_id: group.id, creator_id: owner.id, is_private: false]
    hidden = Keyword.put(shown, :is_private, true)
    recent = generate(past_huddl(shown))
    generate(past_huddl(hidden))
    generate(huddl(shown ++ [date: days_ahead(1), draft: true]))
    generate(huddl(hidden ++ [date: days_ahead(2)]))
    generate(huddl(shown ++ [date: days_ahead(9)]))
    next = generate(huddl(shown ++ [date: days_ahead(4)]))
    Communities.watch_group!(group.id, actor: watcher)

    [%{group: group}] =
      Communities.list_group_watches!(
        actor: watcher,
        load: [group: [:recent_huddlz, :next_huddl]]
      )

    assert Enum.map(group.recent_huddlz, & &1.id) == [recent.id]
    assert group.next_huddl.id == next.id
  end

  test "huddlz by an organizer the watcher blocked don't count",
       %{owner: owner, group: group, watcher: watcher} do
    generate(past_huddl(group_id: group.id, creator_id: owner.id))
    next = generate(huddl(group_id: group.id, creator_id: owner.id))
    Communities.watch_group!(group.id, actor: watcher)
    Huddlz.Accounts.block_huddl_organizer!(next.id, actor: watcher)

    assert [%{group: %{recent_huddlz: [], next_huddl: nil}}] =
             Communities.list_group_watches!(
               actor: watcher,
               load: [group: [:recent_huddlz, :next_huddl]]
             )
  end

  test "deleting an account removes its watches", %{group: group} do
    watcher =
      generate(user_with_password())
      |> Ash.Seed.update!(%{confirmed_at: DateTime.utc_now()})

    watch = Communities.watch_group!(group.id, actor: watcher)
    Huddlz.Accounts.delete_account!(watcher, "Password123!", actor: watcher)

    assert {:error, _} = Ash.get(Huddlz.Communities.GroupWatch, watch.id, authorize?: false)
  end

  defp days_ahead(days), do: Date.add(eastern_today(), days)
end
