defmodule Huddlz.Repo.GiveHuddlTemplatesAHomeGroupTest do
  @moduledoc """
  Runs the migration that gives every recurring series a home group against
  rows as they could stand before it: series with no group of their own, and
  huddlz carrying another group's series.

  A series' home is the group of the earliest-created huddl that carries it.
  Every test migrates up, up again, then down and up, and requires the same
  homes and the same links each time.

  Not async: the migration changes tables, and holds them until the test's
  transaction is rolled back.
  """

  use Huddlz.DataCase, async: false

  alias Ecto.Migration.Runner
  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl.RecurrenceHelper
  alias Huddlz.Generator
  alias Huddlz.Repo

  @version 20_261_130_043_022
  [{migration, _bytecode}] =
    Code.require_file("priv/repo/migrations/#{@version}_give_huddl_templates_a_home_group.exs")

  @migration migration

  setup do
    %{pairing: weekly_series("Thursday pairing"), others: owned_group()}
  end

  test "a series goes to the group of its earliest huddl, however many joined it since", %{
    pairing: pairing,
    others: others
  } do
    joined = for _ <- 1..(length(pairing.huddlz) + 1), do: one_off(others)
    before_the_migration()
    Enum.each(joined, &carry_series(&1, pairing.template_id))

    migrate_every_way()

    assert home_group(pairing.template_id) == pairing.group.id
    assert Enum.all?(pairing.huddlz, &(series_of(&1) == pairing.template_id))
    assert Enum.all?(joined, &(series_of(&1) == nil))
  end

  test "the audit history has no say", %{pairing: pairing, others: others} do
    later = one_off(others)
    Communities.rsvp_huddl!(later, actor: Generator.generate(Generator.user()))
    before_the_migration()

    # The series' own huddlz have no record of being created; the later huddl
    # of another group has one, and it names the series.
    Repo.query!("DELETE FROM huddlz_versions WHERE changes->>'huddl_template_id' = $1", [
      pairing.template_id
    ])

    created_into_series(later, pairing.template_id)
    rsvps_before = Enum.map([later | pairing.huddlz], &rsvps/1)
    assert length(List.flatten(rsvps_before)) == 5

    migrate_every_way()

    assert home_group(pairing.template_id) == pairing.group.id
    assert Enum.all?(pairing.huddlz, &(series_of(&1) == pairing.template_id))
    assert series_of(later) == nil
    assert Enum.map([later | pairing.huddlz], &rsvps/1) == rsvps_before
  end

  test "a series keeps its dates when the huddl that started it is gone", %{
    pairing: pairing,
    others: others
  } do
    [started | [_, _] = remaining] = pairing.huddlz
    later = one_off(others)
    before_the_migration()
    created_into_series(later, pairing.template_id)
    # The starting huddl and the record of its creation are both gone.
    delete_huddl(started)

    Repo.query!("DELETE FROM huddlz_versions WHERE version_source_id = $1", [
      Ecto.UUID.dump!(started.id)
    ])

    # The later huddl's creation record is now the earliest naming the series.
    # Its group has since been deleted, and the huddl with it.
    Repo.query!(
      """
      UPDATE huddlz_versions
      SET version_inserted_at = version_inserted_at - interval '1 year'
      WHERE version_source_id = $1
      """,
      [Ecto.UUID.dump!(later.id)]
    )

    Repo.query!("DELETE FROM groups WHERE id = $1", [Ecto.UUID.dump!(others.id)])

    migrate_every_way()

    assert home_group(pairing.template_id) == pairing.group.id
    assert Enum.all?(remaining, &(series_of(&1) == pairing.template_id))
  end

  test "a series carried only by another group's huddlz is theirs, and stays theirs", %{
    pairing: pairing,
    others: others
  } do
    dates = for _ <- 1..3, do: one_off(others)
    before_the_migration()
    Enum.each(dates, &carry_series(&1, pairing.template_id))
    Enum.each(pairing.huddlz, &delete_huddl/1)

    migrate_every_way()

    assert home_group(pairing.template_id) == others.id
    assert Enum.all?(dates, &(series_of(&1) == pairing.template_id))
  end

  test "huddlz created at the same instant: the one with the lower id is the earliest", %{
    pairing: pairing,
    others: others
  } do
    [first | rest] = pairing.huddlz
    joined = one_off(others)
    before_the_migration()
    Enum.each(rest, &delete_huddl/1)
    carry_series(joined, pairing.template_id)
    created_at_the_same_instant(first, joined)

    migrate_every_way()

    [earliest, other] = Enum.sort_by([first, joined], & &1.id)
    assert home_group(pairing.template_id) == earliest.group_id
    assert series_of(earliest) == pairing.template_id
    assert series_of(other) == nil
  end

  test "a huddl taken out of another group's series keeps everything else", %{
    pairing: pairing,
    others: others
  } do
    huddl = one_off(others)
    going = Generator.generate(Generator.user())
    Communities.rsvp_huddl!(huddl, actor: going)
    before_the_migration()
    carry_series(huddl, pairing.template_id)

    before = row(huddl)
    rsvps_before = rsvps(huddl)
    assert rsvps_before != []

    migrate_every_way()

    assert row(huddl) == %{before | "huddl_template_id" => nil}
    assert rsvps(huddl) == rsvps_before

    # It is an ordinary one-off from here on.
    updated =
      Communities.update_huddl!(
        Communities.get_huddl!(huddl.id, actor: others.owner),
        %{title: "Still ours"},
        actor: others.owner
      )

    assert updated.title == "Still ours"
    assert Enum.map(rsvps(huddl), & &1["user_id"]) == Enum.map(rsvps_before, & &1["user_id"])
  end

  test "a series no huddl carries is left alone, without a home", %{pairing: pairing} do
    before_the_migration()
    Enum.each(pairing.huddlz, &delete_huddl/1)

    migrate_every_way()

    assert home_group(pairing.template_id) == nil
  end

  # Up, up again, then down and up: the same homes and the same links each
  # time, and no series or huddl removed.
  defp migrate_every_way do
    rows_before = counts()

    migrate(:up)
    settled = homes_and_links()
    assert counts() == rows_before

    migrate(:up)
    assert homes_and_links() == settled

    migrate(:down)
    migrate(:up)
    assert homes_and_links() == settled
    assert counts() == rows_before
  end

  defp homes_and_links do
    %{
      homes: Repo.query!("SELECT id, group_id FROM huddl_templates ORDER BY id").rows,
      links: Repo.query!("SELECT id, huddl_template_id FROM huddlz ORDER BY id").rows
    }
  end

  defp counts do
    %{rows: [counts]} =
      Repo.query!("""
      SELECT
        (SELECT count(*) FROM huddl_templates),
        (SELECT count(*) FROM huddlz),
        (SELECT count(*) FROM huddl_attendees)
      """)

    counts
  end

  defp migrate(direction) do
    :ok =
      Runner.run(Repo, Repo.config(), @version, @migration, :forward, direction, direction,
        log: false
      )
  end

  # Back to the tables as they were: a series names no group. Everything a
  # test builds through the application is built before this.
  defp before_the_migration, do: migrate(:down)

  defp owned_group do
    owner = Generator.generate(Generator.user())
    group = Generator.generate(Generator.group(owner_id: owner.id, actor: owner))
    Map.put(group, :owner, owner)
  end

  defp weekly_series(title) do
    %{owner: owner} = group = owned_group()
    today = Generator.eastern_today()

    first =
      Generator.generate(
        Generator.huddl(
          title: title,
          group_id: group.id,
          actor: owner,
          event_type: :virtual,
          virtual_link: "https://meet.example.com/series",
          date: Date.add(today, 7),
          is_recurring: true,
          frequency: "weekly",
          repeat_until: Date.add(today, 21)
        )
      )

    Oban.drain_queue(queue: :default)

    %{
      group: group,
      template_id: first.huddl_template_id,
      huddlz: [first | RecurrenceHelper.future_instances(first)]
    }
  end

  defp one_off(group) do
    Generator.generate(
      Generator.huddl(
        group_id: group.id,
        actor: group.owner,
        event_type: :virtual,
        virtual_link: "https://meet.example.com/one-off",
        date: Date.add(Generator.eastern_today(), 3)
      )
    )
  end

  # No action links a huddl to a series of another group; rows written before
  # that was so could carry one.
  defp carry_series(huddl, template_id) do
    Repo.query!("UPDATE huddlz SET huddl_template_id = $1 WHERE id = $2", [
      Ecto.UUID.dump!(template_id),
      Ecto.UUID.dump!(huddl.id)
    ])
  end

  # A huddl whose own creation record says it was created with the series.
  defp created_into_series(huddl, template_id) do
    carry_series(huddl, template_id)

    Repo.query!(
      """
      UPDATE huddlz_versions
      SET changes = jsonb_set(changes, '{huddl_template_id}', to_jsonb($1::text))
      WHERE version_source_id = $2 AND version_action_type = 'create'
      """,
      [template_id, Ecto.UUID.dump!(huddl.id)]
    )
  end

  defp delete_huddl(huddl) do
    Repo.query!("DELETE FROM huddlz WHERE id = $1", [Ecto.UUID.dump!(huddl.id)])
  end

  defp created_at_the_same_instant(huddl, other) do
    Repo.query!(
      "UPDATE huddlz SET inserted_at = (SELECT inserted_at FROM huddlz WHERE id = $1) WHERE id = $2",
      [Ecto.UUID.dump!(huddl.id), Ecto.UUID.dump!(other.id)]
    )
  end

  defp home_group(template_id) do
    case Repo.query!("SELECT group_id FROM huddl_templates WHERE id = $1", [
           Ecto.UUID.dump!(template_id)
         ]).rows do
      [[nil]] -> nil
      [[group_id]] -> Ecto.UUID.load!(group_id)
      [] -> :no_series
    end
  end

  defp series_of(huddl) do
    case row(huddl)["huddl_template_id"] do
      nil -> nil
      template_id -> Ecto.UUID.load!(template_id)
    end
  end

  defp row(huddl) do
    [row] = rows("SELECT * FROM huddlz WHERE id = $1", huddl)
    row
  end

  defp rsvps(huddl) do
    rows("SELECT * FROM huddl_attendees WHERE huddl_id = $1 ORDER BY id", huddl)
  end

  defp rows(sql, huddl) do
    %{columns: columns, rows: rows} = Repo.query!(sql, [Ecto.UUID.dump!(huddl.id)])
    Enum.map(rows, &Map.new(Enum.zip(columns, &1)))
  end
end
