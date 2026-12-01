defmodule Huddlz.Repo.RepairGroupSlugsTest do
  use Huddlz.DataCase, async: false

  alias Huddlz.Communities.Group
  alias Huddlz.Communities.Group.SlugRepair
  alias Huddlz.Repo

  setup do
    # A series of ordinary group writes on another connection can occupy the
    # public table even with a synchronous ExUnit case. Exercise the same
    # columns and unique indexes on a table private to the sandbox connection.
    Repo.query!("CREATE TEMP TABLE groups (LIKE public.groups INCLUDING ALL) ON COMMIT DROP")
    :ok
  end

  defp group_with_slug(slug) do
    attrs = %{
      name: Ecto.UUID.generate(),
      slug: slug,
      owner_id: Ecto.UUID.generate(),
      location: "Tucson",
      time_zone: "America/Phoenix",
      latitude: 32.2,
      longitude: -110.9
    }

    {1, [group]} = Repo.insert_all(Group, [attrs], prefix: "pg_temp", returning: true)
    group
  end

  defp repair, do: SlugRepair.run(Repo)

  defp reload(group), do: Repo.get!(Group, group.id, prefix: "pg_temp")
  defp slug(group), do: reload(group).slug

  test "rewrites slugs that break the rule" do
    repaired = [
      {group_with_slug("Under_Score Club"), "under-score-club"},
      {group_with_slug("__Café/Münch en__"), "caf-m-nch-en"},
      {group_with_slug(String.duplicate("ab-", 700)), String.duplicate("ab-", 84) <> "ab"},
      {group_with_slug("🔥🔥🔥"), "group"}
    ]

    assert :ok = repair()

    for {group, expected} <- repaired do
      assert slug(group) == expected
    end
  end

  test "leaves slugs that follow the rule alone" do
    kept = [
      group_with_slug("book-club"),
      group_with_slug("-odd--but-allowed-"),
      group_with_slug(String.duplicate("a", 255))
    ]

    assert :ok = repair()

    for group <- kept do
      after_repair = reload(group)
      assert after_repair.slug == group.slug
      assert after_repair.updated_at == group.updated_at
    end
  end

  test "repairs all 30,000 legacy addresses in one transaction" do
    assert %{num_rows: 30_000} =
             Repo.query!("""
             INSERT INTO groups (name, slug, owner_id, location, latitude, longitude, time_zone)
             SELECT 'Club ' || n, ' Legacy Club ' || n || ' ', gen_random_uuid(),
                    'Tucson', 32.2, -110.9, 'America/Phoenix'
             FROM generate_series(1, 30000) AS n
             """)

    assert :ok = repair()

    assert %{rows: [[30_000]]} =
             Repo.query!("""
             SELECT count(*) FROM groups
             WHERE slug = 'legacy-' || replace(lower(name::text), ' ', '-')
             """)
  end

  test "keeps repaired slugs unique" do
    taken = group_with_slug("readers")
    first = group_with_slug("Readers")
    second = group_with_slug("READERS")

    assert :ok = repair()

    assert slug(taken) == "readers"
    assert slug(first) == "readers-" <> String.slice(first.id, 0, 8)
    assert slug(second) == "readers-" <> String.slice(second.id, 0, 8)
  end

  test "keeps looking until a slug is free" do
    broken = group_with_slug("CLUB")
    group_with_slug("club")
    group_with_slug("club-" <> String.slice(broken.id, 0, 8))
    group_with_slug("club-" <> broken.id)

    assert :ok = repair()

    assert slug(broken) == "club-" <> broken.id <> "-3"
  end

  test "never hands out the address of the page that creates a group" do
    shadowed = group_with_slug("new")
    shouting = group_with_slug("NEW")

    assert :ok = repair()

    assert slug(shadowed) == "new-" <> String.slice(shadowed.id, 0, 8)
    assert slug(shouting) == "new-" <> String.slice(shouting.id, 0, 8)
  end

  test "leaves the caller's own lock wait as it found it" do
    group_with_slug("Needs_Repair")
    Repo.query!("SET LOCAL lock_timeout = '2s'")

    assert :ok = repair()

    assert %{rows: [["2s"]]} = Repo.query!("SHOW lock_timeout")
  end

  test "an unfinished repair coalesces later schedules until it completes" do
    first = SlugRepair.new(%{}, meta: %{cron_expr: "@reboot"}) |> Oban.insert!()
    job = where(Oban.Job, id: ^first.id)
    yesterday = DateTime.add(DateTime.utc_now(), -2, :day)

    for state <- ["scheduled", "available", "executing", "retryable"] do
      Repo.update_all(job, set: [state: state, inserted_at: yesterday])
      next = SlugRepair.new(%{}, meta: %{cron_expr: "30 3 * * *"}) |> Oban.insert!()
      assert next.conflict?
      assert next.id == first.id
    end

    Repo.update_all(job, set: [state: "completed"])
    refute (SlugRepair.new(%{}) |> Oban.insert!()).conflict?
  end

  test "the scheduled job runs the repair" do
    group = group_with_slug("Written_By An Old Server")
    assert :ok = SlugRepair.perform(%Oban.Job{})
    assert slug(group) == "written-by-an-old-server"
  end

  test "running it again changes nothing" do
    groups = [
      group_with_slug("Twice_Run"),
      group_with_slug("twice-run"),
      group_with_slug(String.duplicate("x", 2000))
    ]

    assert :ok = repair()
    once = Enum.map(groups, &slug/1)
    assert :ok = repair()

    assert Enum.map(groups, &slug/1) == once
    assert Enum.all?(once, &(&1 =~ ~r/\A[a-z0-9-]{1,255}\z/))
  end
end
