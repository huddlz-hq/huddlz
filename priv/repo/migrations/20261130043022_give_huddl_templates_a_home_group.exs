defmodule Huddlz.Repo.Migrations.GiveHuddlTemplatesAHomeGroup do
  @moduledoc """
  Gives every recurring series (`huddl_templates`) the one group it belongs to
  (`group_id`), and makes a one-off of any huddl that carries a series of a
  group other than its own.

  A detached huddl keeps everything but its place in the series: its RSVPs,
  waitlist, cover and schedule are untouched.

  Safe to run again: each step only touches rows the step before left
  unsettled, and the constraints are dropped before they are added.
  """

  use Ecto.Migration

  def up do
    alter table(:huddl_templates) do
      add_if_not_exists :group_id, :uuid
    end

    # A series' home is the group of the huddl that started it.
    #
    # The audit history records each huddl being created, and with which
    # series. The earliest such record for a series is the huddl that started
    # it, provided no huddl carrying the series without a record of its own was
    # added before then: the record of a later huddl proves nothing about
    # huddlz that were there first. When it is the start, its group is the
    # home, however many huddlz carry the series elsewhere; if that group is
    # gone the series has no home.
    #
    # Otherwise (the series' first huddlz predate the history, or their records
    # have expired) the home is the group holding most of the series' huddlz.
    # Groups holding as many as each other: the one whose huddl was added
    # first, then the lower group id.
    #
    # Either way a huddl whose own creation record shows it was created
    # outside the series joined it afterwards, and does not count.
    execute """
    WITH homeless AS (
      SELECT id FROM huddl_templates WHERE group_id IS NULL
    ),
    carrier AS (
      SELECT h.id, h.huddl_template_id AS template_id, h.group_id, h.inserted_at
      FROM huddlz AS h
      JOIN homeless ON homeless.id = h.huddl_template_id
    ),
    created AS (
      SELECT DISTINCT ON (v.version_source_id)
        v.version_source_id AS huddl_id,
        v.changes->>'huddl_template_id' AS template_id,
        v.changes->>'group_id' AS group_id,
        v.version_inserted_at AS recorded_at
      FROM huddlz_versions AS v
      WHERE v.version_action_type = 'create'
        AND v.changes ? 'huddl_template_id'
      ORDER BY v.version_source_id, v.version_inserted_at ASC, v.id ASC
    ),
    started AS (
      SELECT DISTINCT ON (c.template_id) c.template_id, c.group_id, c.recorded_at
      FROM created AS c
      WHERE c.template_id IS NOT NULL
        AND c.group_id IS NOT NULL
      ORDER BY c.template_id, c.recorded_at ASC, c.huddl_id ASC
    ),
    member AS (
      SELECT carrier.*, c.huddl_id IS NOT NULL AS recorded
      FROM carrier
      LEFT JOIN created AS c ON c.huddl_id = carrier.id
      WHERE c.huddl_id IS NULL OR c.template_id = carrier.template_id::text
    ),
    unrecorded AS (
      SELECT template_id, min(inserted_at) AS first_added
      FROM member
      WHERE NOT recorded
      GROUP BY template_id
    ),
    largest_group AS (
      SELECT DISTINCT ON (template_id) template_id, group_id
      FROM (
        SELECT template_id, group_id, count(*) AS huddlz, min(inserted_at) AS first_added
        FROM member
        GROUP BY template_id, group_id
      ) AS held
      ORDER BY template_id, huddlz DESC, first_added ASC, group_id ASC
    ),
    home AS (
      SELECT
        homeless.id AS template_id,
        CASE
          WHEN started.template_id IS NOT NULL
            AND (unrecorded.first_added IS NULL OR unrecorded.first_added > started.recorded_at)
          THEN (SELECT g.id FROM groups AS g WHERE g.id = started.group_id::uuid)
          ELSE largest_group.group_id
        END AS group_id
      FROM homeless
      LEFT JOIN started ON started.template_id = homeless.id::text
      LEFT JOIN unrecorded ON unrecorded.template_id = homeless.id
      LEFT JOIN largest_group ON largest_group.template_id = homeless.id
    )
    UPDATE huddl_templates AS t
    SET group_id = home.group_id
    FROM home
    WHERE t.id = home.template_id
      AND home.group_id IS NOT NULL
      AND t.group_id IS NULL
    """

    # A huddl in any other group becomes a one-off. So does a huddl carrying a
    # series left without a home.
    execute """
    UPDATE huddlz AS h
    SET huddl_template_id = NULL
    FROM huddl_templates AS t
    WHERE h.huddl_template_id = t.id
      AND h.group_id IS DISTINCT FROM t.group_id
    """

    # What is left without a home is a series no huddl belongs to.
    execute """
    DELETE FROM huddl_templates
    WHERE group_id IS NULL
    """

    # The column stays optional. Servers of the release before this one keep
    # running while this one rolls out, and they start series without a group;
    # the application requires one of every series it starts, and gives a home
    # to any it finds without.
    drop_if_exists constraint(:huddl_templates, "huddl_templates_group_id_fkey")

    alter table(:huddl_templates) do
      modify :group_id,
             references(:groups,
               column: :id,
               name: "huddl_templates_group_id_fkey",
               type: :uuid,
               prefix: "public",
               on_delete: :delete_all
             )
    end

    create_if_not_exists index(:huddl_templates, [:group_id])

    # A series now goes when its group does. Its huddlz go with the same group,
    # and the reference no longer holds either deletion up.
    drop_if_exists constraint(:huddlz, "huddlz_huddl_template_id_fkey")

    alter table(:huddlz) do
      modify :huddl_template_id,
             references(:huddl_templates,
               column: :id,
               name: "huddlz_huddl_template_id_fkey",
               type: :uuid,
               prefix: "public",
               on_delete: :nilify_all
             )
    end
  end

  # The huddlz detached on the way up stay one-offs: nothing records which
  # series they carried.
  def down do
    drop_if_exists constraint(:huddlz, "huddlz_huddl_template_id_fkey")

    alter table(:huddlz) do
      modify :huddl_template_id,
             references(:huddl_templates,
               column: :id,
               name: "huddlz_huddl_template_id_fkey",
               type: :uuid,
               prefix: "public"
             )
    end

    drop_if_exists index(:huddl_templates, [:group_id])

    drop_if_exists constraint(:huddl_templates, "huddl_templates_group_id_fkey")

    alter table(:huddl_templates) do
      remove_if_exists :group_id, :uuid
    end
  end
end
