defmodule Huddlz.Repo.RepairGroupSlugsTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Communities.Group
  alias Huddlz.Repo

  alias Huddlz.Repo.Migrations.RepairGroupSlugs

  # Already loaded when this run applied the migration.
  unless Code.ensure_loaded?(RepairGroupSlugs) do
    Code.require_file("priv/repo/migrations/20261130121500_repair_group_slugs.exs")
  end

  setup do
    %{owner: generate(user())}
  end

  defp group_with_slug(owner, slug) do
    generate(group(actor: owner)) |> Ash.Seed.update!(%{slug: slug})
  end

  defp repair, do: Repo.query!(RepairGroupSlugs.repair_sql())

  defp slug(group), do: Ash.get!(Group, group.id, authorize?: false).slug

  test "rewrites slugs that break the rule", %{owner: owner} do
    repaired = [
      {group_with_slug(owner, "Under_Score Club"), "under-score-club"},
      {group_with_slug(owner, "__Café/Münch en__"), "caf-m-nch-en"},
      {group_with_slug(owner, String.duplicate("ab-", 700)), String.duplicate("ab-", 84) <> "ab"},
      {group_with_slug(owner, "🔥🔥🔥"), "group"}
    ]

    repair()

    for {group, expected} <- repaired do
      assert slug(group) == expected
    end
  end

  test "leaves slugs that follow the rule alone", %{owner: owner} do
    kept = [
      group_with_slug(owner, "book-club"),
      group_with_slug(owner, "-odd--but-allowed-"),
      group_with_slug(owner, String.duplicate("a", 255))
    ]

    before = Enum.map(kept, &Ash.get!(Group, &1.id, authorize?: false))
    repair()

    for group <- before do
      after_repair = Ash.get!(Group, group.id, authorize?: false)
      assert after_repair.slug == group.slug
      assert after_repair.updated_at == group.updated_at
    end
  end

  test "keeps repaired slugs unique", %{owner: owner} do
    taken = group_with_slug(owner, "readers")
    first = group_with_slug(owner, "Readers")
    second = group_with_slug(owner, "READERS")

    repair()

    assert slug(taken) == "readers"
    assert slug(first) == "readers-" <> String.slice(first.id, 0, 8)
    assert slug(second) == "readers-" <> String.slice(second.id, 0, 8)
  end

  test "running it again changes nothing", %{owner: owner} do
    groups = [
      group_with_slug(owner, "Twice_Run"),
      group_with_slug(owner, "twice-run"),
      group_with_slug(owner, String.duplicate("x", 2000))
    ]

    repair()
    once = Enum.map(groups, &slug/1)
    repair()

    assert Enum.map(groups, &slug/1) == once
    assert Enum.all?(once, &(&1 =~ ~r/\A[a-z0-9-]{1,255}\z/))
  end
end
