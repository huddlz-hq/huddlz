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

    # A series is started by creating its first huddl, and the audit history
    # records that huddl being created with the series. Its group is the
    # series' home. Huddlz that joined the series later, however many, never
    # decide it.
    execute """
    UPDATE huddl_templates AS t
    SET group_id = started.group_id
    FROM (
      SELECT DISTINCT ON (v.changes->>'huddl_template_id')
        (v.changes->>'huddl_template_id')::uuid AS template_id,
        (v.changes->>'group_id')::uuid AS group_id
      FROM huddlz_versions AS v
      WHERE v.version_action_type = 'create'
        AND v.changes->>'huddl_template_id' IS NOT NULL
        AND v.changes->>'group_id' IS NOT NULL
      ORDER BY v.changes->>'huddl_template_id', v.version_inserted_at ASC, v.id ASC
    ) AS started
    JOIN groups AS g ON g.id = started.group_id
    WHERE t.id = started.template_id
      AND t.group_id IS NULL
    """

    # A series with no such record (its history has expired, or it was never
    # written through the application) takes the group holding most of its
    # huddlz; a tie goes to the group whose huddl was added first.
    execute """
    UPDATE huddl_templates AS t
    SET group_id = (
      SELECT h.group_id
      FROM huddlz AS h
      WHERE h.huddl_template_id = t.id
      GROUP BY h.group_id
      ORDER BY count(*) DESC, min(h.inserted_at) ASC, h.group_id ASC
      LIMIT 1
    )
    WHERE t.group_id IS NULL
      AND NOT EXISTS (
        SELECT 1
        FROM huddlz_versions AS v
        WHERE v.version_action_type = 'create'
          AND v.changes->>'huddl_template_id' = t.id::text
      )
    """

    # A huddl in any other group becomes a one-off. So does every huddl of a
    # series left without a home: the group that started it is gone.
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

    drop_if_exists constraint(:huddl_templates, "huddl_templates_group_id_fkey")

    alter table(:huddl_templates) do
      modify :group_id,
             references(:groups,
               column: :id,
               name: "huddl_templates_group_id_fkey",
               type: :uuid,
               prefix: "public",
               on_delete: :delete_all
             ),
             null: false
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
