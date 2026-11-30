defmodule Huddlz.Repo.Migrations.GiveHuddlTemplatesAHomeGroup do
  @moduledoc """
  Gives every recurring series (`huddl_templates`) the one group it belongs to
  (`group_id`), and makes a one-off of any huddl that carries a series of a
  group other than its own.

  A series' home is the group of the earliest-created huddl that carries it.
  The huddl that starts a series is created with it, and its later dates are
  created after it in the same group, so the earliest is in the group the
  series started in; a huddl attached from another group came later.

  Nothing is deleted. A detached huddl keeps everything but its place in the
  series: its RSVPs, waitlist, cover and schedule are untouched. A series no
  huddl carries is left as it is, without a home; nothing reads it.

  Safe to run again, and to roll back and run again: the earliest huddl of a
  series is never detached, so the same home is picked every time.
  """

  use Ecto.Migration

  def up do
    alter table(:huddl_templates) do
      add_if_not_exists :group_id, :uuid
    end

    # Finds a series' earliest huddl, here and wherever a series written
    # without a group is read.
    create_if_not_exists index(:huddlz, [:huddl_template_id, :inserted_at, :id])

    execute """
    UPDATE huddl_templates AS t
    SET group_id = (
      SELECT h.group_id
      FROM huddlz AS h
      WHERE h.huddl_template_id = t.id
      ORDER BY h.inserted_at ASC, h.id ASC
      LIMIT 1
    )
    WHERE t.group_id IS NULL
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
