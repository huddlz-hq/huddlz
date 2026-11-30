defmodule Huddlz.Repo.Migrations.GiveHuddlTemplatesAHomeGroup do
  @moduledoc """
  Gives every recurring series (`huddl_templates`) one home group (`group_id`)
  and detaches any huddl that points at another group's series so it becomes a
  one-off. Safe on a populated table and re-runnable.
  """

  use Ecto.Migration

  def up do
    alter table(:huddl_templates) do
      add_if_not_exists :group_id, :uuid
    end

    # Backfill each series's home group from the huddlz that carry it,
    # preferring the group with the most occurrences and breaking ties by the
    # earliest inserted occurrence.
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
    """

    # Detach any huddl carrying a series that belongs to another group so it
    # becomes a one-off.
    execute """
    UPDATE huddlz AS h
    SET huddl_template_id = NULL
    FROM huddl_templates AS t
    WHERE h.huddl_template_id = t.id
      AND h.group_id <> t.group_id
    """

    # Remove orphaned templates with no huddlz referencing them so group_id can
    # be made required without failing on stale empty templates.
    execute """
    DELETE FROM huddl_templates AS t
    WHERE t.group_id IS NULL
      AND NOT EXISTS (
        SELECT 1 FROM huddlz AS h WHERE h.huddl_template_id = t.id
      )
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
