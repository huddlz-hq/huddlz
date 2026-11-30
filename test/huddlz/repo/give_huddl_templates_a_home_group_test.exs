defmodule Huddlz.Repo.GiveHuddlTemplatesAHomeGroupTest do
  @moduledoc """
  Runs the migration that gives every recurring series a home group against
  rows as they could stand before it: series with no group of their own, and
  huddlz carrying another group's series.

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
    pairing = weekly_series("Thursday pairing")
    book_club = weekly_series("Book club")
    walks = weekly_series("Sunday walks")
    others = owned_group()

    %{pairing: pairing, book_club: book_club, walks: walks, others: others}
  end

  # Back to the tables as they were: a series names no group. Everything a
  # test builds through the application is built before this.
  defp before_the_migration, do: migrate(:down)

  test "a series goes home to the group that started it, however many huddlz joined it since",
       %{pairing: pairing, others: others} do
    joined = for _ <- 1..(length(pairing.huddlz) + 1), do: one_off(others)
    before_the_migration()
    Enum.each(joined, &carry_series(&1, pairing.template_id))

    migrate(:up)

    assert home_group(pairing.template_id) == pairing.group.id
    assert Enum.all?(pairing.huddlz, &(series_of(&1) == pairing.template_id))
    assert Enum.all?(joined, &(series_of(&1) == nil))
  end

  test "huddlz created into a series later do not outvote the huddl that started it", %{
    pairing: pairing,
    others: others
  } do
    joined = for _ <- 1..(length(pairing.huddlz) + 1), do: one_off(others)
    before_the_migration()
    Enum.each(joined, &created_into_series(&1, pairing.template_id))

    migrate(:up)

    assert home_group(pairing.template_id) == pairing.group.id
    assert Enum.all?(pairing.huddlz, &(series_of(&1) == pairing.template_id))
    assert Enum.all?(joined, &(series_of(&1) == nil))
  end

  test "an older huddl attached to a series is not taken for its first huddl", %{
    pairing: pairing,
    others: others
  } do
    older = one_off(others)
    before_the_migration()
    added_long_ago(older)
    carry_series(older, pairing.template_id)

    migrate(:up)

    assert home_group(pairing.template_id) == pairing.group.id
    assert series_of(older) == nil
  end

  # The audit history proves where a series started only when it holds the
  # creation of the series' first huddl. A later huddl's record proves nothing
  # about the huddlz that were there before it.
  test "a later huddl's creation record does not take a series from older huddlz without one",
       %{pairing: pairing, others: others} do
    later = one_off(others)
    Communities.rsvp_huddl!(later, actor: Generator.generate(Generator.user()))
    before_the_migration()
    forget_history(pairing.template_id)
    created_into_series(later, pairing.template_id)
    rsvps_before = Enum.map([later | pairing.huddlz], &rsvps/1)

    migrate(:up)

    assert home_group(pairing.template_id) == pairing.group.id
    assert Enum.all?(pairing.huddlz, &(series_of(&1) == pairing.template_id))
    assert series_of(later) == nil
    assert Enum.map([later | pairing.huddlz], &rsvps/1) == rsvps_before
  end

  test "groups holding as much of a series as each other: the one whose huddl was added first",
       %{pairing: pairing, others: others} do
    later = one_off(others)
    before_the_migration()
    forget_history(pairing.template_id)
    [first | rest] = pairing.huddlz
    Enum.each(rest, &leave_series/1)
    created_into_series(later, pairing.template_id)

    migrate(:up)

    assert home_group(pairing.template_id) == pairing.group.id
    assert series_of(first) == pairing.template_id
    assert series_of(later) == nil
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

    migrate(:up)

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

  test "without a record of who started it, a series goes to the group holding most of it", %{
    book_club: book_club,
    others: others
  } do
    joined = one_off(others)
    before_the_migration()
    forget_history(book_club.template_id)
    carry_series(joined, book_club.template_id)

    migrate(:up)

    assert home_group(book_club.template_id) == book_club.group.id
    assert Enum.all?(book_club.huddlz, &(series_of(&1) == book_club.template_id))
    assert series_of(joined) == nil
  end

  test "a series whose group is gone is removed, and a huddl that carried it is a one-off", %{
    walks: walks,
    pairing: pairing,
    others: others
  } do
    joined = one_off(others)
    before_the_migration()
    carry_series(joined, walks.template_id)
    Repo.query!("DELETE FROM groups WHERE id = $1", [Ecto.UUID.dump!(walks.group.id)])

    migrate(:up)

    assert home_group(walks.template_id) == :no_series
    assert series_of(joined) == nil
    # Nothing else is disturbed.
    assert home_group(pairing.template_id) == pairing.group.id
  end

  test "a series whose group is gone does not pass to a group whose huddl was created into it",
       %{walks: walks, others: others} do
    later = one_off(others)
    before_the_migration()
    created_into_series(later, walks.template_id)
    Repo.query!("DELETE FROM groups WHERE id = $1", [Ecto.UUID.dump!(walks.group.id)])

    migrate(:up)

    assert home_group(walks.template_id) == :no_series
    assert series_of(later) == nil
  end

  test "a series none of whose huddlz is left stays with the group that started it", %{
    walks: walks,
    others: others
  } do
    later = one_off(others)
    before_the_migration()
    created_into_series(later, walks.template_id)

    Enum.each(walks.huddlz, fn huddl ->
      Repo.query!("DELETE FROM huddlz WHERE id = $1", [Ecto.UUID.dump!(huddl.id)])
    end)

    migrate(:up)

    assert home_group(walks.template_id) == walks.group.id
    assert series_of(later) == nil
  end

  test "running it again changes nothing", %{
    pairing: pairing,
    book_club: book_club,
    others: others
  } do
    joined = one_off(others)
    before_the_migration()
    carry_series(joined, pairing.template_id)

    migrate(:up)
    settled = snapshot([pairing, book_club], [joined])

    migrate(:up)

    assert snapshot([pairing, book_club], [joined]) == settled
  end

  defp migrate(direction) do
    :ok =
      Runner.run(Repo, Repo.config(), @version, @migration, :forward, direction, direction,
        log: false
      )
  end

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

  defp leave_series(huddl) do
    Repo.query!("UPDATE huddlz SET huddl_template_id = NULL WHERE id = $1", [
      Ecto.UUID.dump!(huddl.id)
    ])
  end

  defp added_long_ago(huddl) do
    Repo.query!("UPDATE huddlz SET inserted_at = inserted_at - interval '1 year' WHERE id = $1", [
      Ecto.UUID.dump!(huddl.id)
    ])
  end

  defp forget_history(template_id) do
    Repo.query!("DELETE FROM huddlz_versions WHERE changes->>'huddl_template_id' = $1", [
      template_id
    ])
  end

  defp home_group(template_id) do
    case Repo.query!("SELECT group_id FROM huddl_templates WHERE id = $1", [
           Ecto.UUID.dump!(template_id)
         ]).rows do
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

  defp snapshot(series, huddlz) do
    %{
      homes: Enum.map(series, &home_group(&1.template_id)),
      series: Enum.map(series, fn %{huddlz: huddlz} -> Enum.map(huddlz, &row/1) end),
      huddlz: Enum.map(huddlz, &row/1)
    }
  end
end
