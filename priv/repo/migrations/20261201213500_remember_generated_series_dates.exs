defmodule Huddlz.Repo.Migrations.RememberGeneratedSeriesDates do
  use Ecto.Migration

  def up do
    create table(:huddl_series_dates, primary_key: false) do
      add :huddl_template_id, references(:huddl_templates, type: :uuid, on_delete: :delete_all),
        primary_key: true

      add :starts_at, :utc_datetime, primary_key: true
    end

    # Several existing huddlz (including a cancelled date and its replacement)
    # can occupy one slot. Record it once without choosing or changing a huddl.
    # Also retain the original slot of a moved date when its creation snapshot
    # names the same series and group. A retry must respect that move.
    execute """
    INSERT INTO huddl_series_dates (huddl_template_id, starts_at)
    SELECT t.id, h.starts_at
    FROM huddl_templates t
    JOIN huddlz h ON h.huddl_template_id = t.id AND h.group_id = t.group_id
    UNION
    SELECT t.id, (v.changes->>'starts_at')::timestamptz AT TIME ZONE 'UTC'
    FROM huddl_templates t
    JOIN huddlz h ON h.huddl_template_id = t.id AND h.group_id = t.group_id
    JOIN huddlz_versions v ON v.version_source_id = h.id
    WHERE v.version_action_type = 'create'
      AND v.changes->>'huddl_template_id' = t.id::text
      AND v.changes->>'group_id' = t.group_id::text
      AND v.changes->>'starts_at' IS NOT NULL
    """
  end

  def down do
    drop table(:huddl_series_dates)
  end
end
