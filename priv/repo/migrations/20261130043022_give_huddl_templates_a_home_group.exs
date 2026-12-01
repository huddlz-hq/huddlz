defmodule Huddlz.Repo.Migrations.GiveHuddlTemplatesAHomeGroup do
  @moduledoc """
  Stores the founding group of a recurring series when its origin is known.
  AddHuddlTemplate creates a fresh series, its starting huddl and a generation
  job naming that huddl in one transaction. The huddl creation snapshot records
  the series id and group at birth, even if the draft is later hard-deleted.

  For older rows, the generation job identifies the founder's creation snapshot.
  During rollout, database defaults also identify snapshots written in the series'
  own creation transaction. A caller who receives an existing series id writes
  in a later transaction. Neither deleting the founder nor generating later dates
  can make another group's huddl its founder. Missing or conflicting evidence
  leaves the home unknown and every carrier untouched. Readers then see one-offs.

  A second up preserves settled homes and links. A detached huddl keeps its
  RSVPs, waitlist, cover and schedule. Down drops every stored home and the
  transaction stamps. It cannot restore cleared series links. A later up can
  recover only homes still established by a retained generation job and birth
  snapshot. Even a previously settled series can come back without a home
  after its last huddl is removed and its creation evidence expires.
  """

  use Ecto.Migration

  def up do
    alter table(:huddl_templates) do
      add_if_not_exists :group_id, :uuid
    end

    # Separate ADD and SET DEFAULT so pre-migration rows keep NULL and no
    # historical rows get stamped with the migration's transaction.
    for table <- ["huddl_templates", "huddlz_versions"] do
      execute "ALTER TABLE #{table} ADD COLUMN IF NOT EXISTS creation_xid xid8"
      execute "ALTER TABLE #{table} ALTER COLUMN creation_xid SET DEFAULT pg_current_xact_id()"
    end

    create_if_not_exists index(:huddlz, [:huddl_template_id, :inserted_at, :id])

    execute """
    CREATE INDEX IF NOT EXISTS huddlz_versions_series_creation_index
    ON huddlz_versions ((changes->>'huddl_template_id'))
    WHERE version_action_type = 'create' AND changes->>'huddl_template_id' IS NOT NULL
    """

    execute """
    CREATE INDEX IF NOT EXISTS oban_series_founder_index ON oban_jobs ((args->>'huddl_id'))
    WHERE worker = 'Huddlz.Communities.Workers.RegenerateRecurringSeries'
    """

    execute """
    CREATE OR REPLACE FUNCTION huddl_series_origin(series_id uuid)
    RETURNS uuid LANGUAGE sql STABLE AS $origin$
      SELECT g.id
      FROM groups g
      WHERE g.id = (
        SELECT min(v.changes->>'group_id')::uuid
        FROM huddl_templates t
        JOIN huddlz_versions v ON v.changes->>'huddl_template_id' = t.id::text
        WHERE t.id = series_id AND v.version_action_type = 'create'
          AND (v.creation_xid = t.creation_xid OR EXISTS (
            SELECT 1 FROM oban_jobs j
            WHERE j.worker = 'Huddlz.Communities.Workers.RegenerateRecurringSeries'
              AND j.args->>'huddl_id' = v.version_source_id::text
          ))
        HAVING count(DISTINCT v.changes->>'group_id') = 1
      )
    $origin$
    """

    execute """
    UPDATE huddl_templates SET group_id = huddl_series_origin(id)
    WHERE group_id IS NULL
    """

    # A huddl in any other group becomes a one-off.
    execute """
    UPDATE huddlz AS h
    SET huddl_template_id = NULL
    FROM huddl_templates AS t
    WHERE h.huddl_template_id = t.id
      AND h.group_id <> t.group_id
    """

    # The column stays optional. Servers of the release before this one keep
    # running while this one rolls out, and they start series without a group.
    # The application requires one of every series it starts, and reads a
    # series written without one by the same rule as above.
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
    execute "DROP FUNCTION IF EXISTS huddl_series_origin(uuid)"
    execute "DROP INDEX IF EXISTS huddlz_versions_series_creation_index"
    execute "DROP INDEX IF EXISTS oban_series_founder_index"

    for table <- ["huddl_templates", "huddlz_versions"] do
      execute "ALTER TABLE #{table} DROP COLUMN IF EXISTS creation_xid"
    end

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

    drop_if_exists index(:huddlz, [:huddl_template_id, :inserted_at, :id])
  end
end
