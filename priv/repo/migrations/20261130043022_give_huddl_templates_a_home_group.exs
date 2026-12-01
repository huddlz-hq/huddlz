defmodule Huddlz.Repo.Migrations.GiveHuddlTemplatesAHomeGroup do
  @moduledoc """
  Stores the founding group of a recurring series when its origin is known.
  AddHuddlTemplate creates a fresh series, its starting huddl and a generation
  job naming that huddl in one transaction. The huddl creation snapshot records
  the series id and group at birth, even if the draft is later hard-deleted.

  A retained generation job identifies the founder's creation snapshot for an
  existing series. When those snapshots identify exactly one surviving group,
  the migration stores that home and detaches huddlz in other groups. Missing
  or conflicting evidence leaves the home unknown and every carrier untouched.

  A second up preserves settled homes and links. A detached huddl keeps its
  RSVPs, waitlist, cover and schedule. Down drops every stored home.
  It cannot restore cleared series links. A later up can
  recover only homes still established by a retained generation job and birth
  snapshot. Even a previously settled series can come back without a home
  after its last huddl is removed and its creation evidence expires.
  """

  use Ecto.Migration

  def up do
    alter table(:huddl_templates) do
      add_if_not_exists :group_id, :uuid
    end

    execute """
    WITH origins AS (
      SELECT v.changes->>'huddl_template_id' AS series_id,
             min(v.changes->>'group_id')::uuid AS group_id
      FROM huddlz_versions v
      WHERE v.version_action_type = 'create'
        AND v.changes->>'huddl_template_id' IS NOT NULL
        AND EXISTS (
          SELECT 1 FROM oban_jobs j
          WHERE j.worker = 'Huddlz.Communities.Workers.RegenerateRecurringSeries'
            AND j.args->>'huddl_id' = v.version_source_id::text
        )
      GROUP BY v.changes->>'huddl_template_id'
      HAVING count(DISTINCT v.changes->>'group_id') = 1
    )
    UPDATE huddl_templates AS t
    SET group_id = g.id
    FROM origins o JOIN groups g ON g.id = o.group_id
    WHERE t.group_id IS NULL AND t.id::text = o.series_id
    """

    # A huddl in any other group becomes a one-off.
    execute """
    UPDATE huddlz AS h
    SET huddl_template_id = NULL
    FROM huddl_templates AS t
    WHERE h.huddl_template_id = t.id
      AND h.group_id <> t.group_id
    """

    # Historical series without a provable home keep NULL.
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
