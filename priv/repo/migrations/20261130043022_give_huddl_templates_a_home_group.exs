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
    # Its first huddl is the earliest added of the huddlz carrying it. A huddl
    # whose own creation record shows it was created outside the series joined
    # it afterwards and is left out, here and in the count below.
    #
    # When the audit history holds the first huddl's creation with the series,
    # that settles it: its group is the home, however many huddlz carry the
    # series elsewhere. A creation record of any later huddl proves nothing
    # about the huddlz that were there before it, so when the first huddl has
    # none (it predates the history, or the record has expired) the home is the
    # group holding most of the series' huddlz. Groups holding as many as each
    # other: the one whose huddl was added first, then the lower group id.
    execute """
    WITH created AS (
      SELECT DISTINCT ON (v.version_source_id)
        v.version_source_id AS huddl_id,
        v.changes->>'huddl_template_id' AS template_id
      FROM huddlz_versions AS v
      WHERE v.version_action_type = 'create'
        AND v.changes ? 'huddl_template_id'
      ORDER BY v.version_source_id, v.version_inserted_at ASC, v.id ASC
    ),
    member AS (
      SELECT
        h.id,
        h.huddl_template_id AS template_id,
        h.group_id,
        h.inserted_at,
        c.huddl_id IS NOT NULL AS created_with_series
      FROM huddlz AS h
      JOIN huddl_templates AS t ON t.id = h.huddl_template_id
      LEFT JOIN created AS c ON c.huddl_id = h.id
      WHERE t.group_id IS NULL
        AND (c.huddl_id IS NULL OR c.template_id = h.huddl_template_id::text)
    ),
    first_huddl AS (
      SELECT DISTINCT ON (template_id) template_id, group_id, created_with_series
      FROM member
      ORDER BY template_id, inserted_at ASC, id ASC
    ),
    largest_group AS (
      SELECT DISTINCT ON (template_id) template_id, group_id
      FROM (
        SELECT template_id, group_id, count(*) AS huddlz, min(inserted_at) AS first_added
        FROM member
        GROUP BY template_id, group_id
      ) AS held
      ORDER BY template_id, huddlz DESC, first_added ASC, group_id ASC
    )
    UPDATE huddl_templates AS t
    SET group_id =
      CASE
        WHEN first_huddl.created_with_series THEN first_huddl.group_id
        ELSE largest_group.group_id
      END
    FROM first_huddl
    JOIN largest_group USING (template_id)
    WHERE t.id = first_huddl.template_id
      AND t.group_id IS NULL
    """

    # A huddl in any other group becomes a one-off. So does a huddl carrying a
    # series left without a home: none of its huddlz was created with it.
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
