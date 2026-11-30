defmodule Huddlz.Repo.Migrations.RepairGroupSlugs do
  @moduledoc """
  Rewrites group slugs that break the slug rule: lowercase letters, digits
  and hyphens only, 1 to 255 characters.

  A broken slug is lowercased, every run of other characters becomes one
  hyphen, hyphens at either end are dropped and the result is cut to 255
  characters; a slug with nothing left becomes "group". If another group
  already has that slug, the first eight characters of the group's id are
  appended, and its whole id if that is taken too. Rows are handled oldest
  first, so the outcome depends only on the data, and a second run finds
  nothing to change.
  """

  use Ecto.Migration

  def up, do: execute(repair_sql())

  # The old slugs are not kept.
  def down, do: :ok

  def repair_sql do
    """
    DO $$
    DECLARE
      broken record;
      base text;
      candidate text;
    BEGIN
      FOR broken IN
        SELECT id, slug FROM groups
        WHERE slug !~ '^[a-z0-9-]+$' OR char_length(slug) > 255
        ORDER BY created_at, id
      LOOP
        base := btrim(regexp_replace(lower(broken.slug), '[^a-z0-9]+', '-', 'g'), '-');
        base := rtrim(left(base, 255), '-');

        IF base = '' THEN
          base := 'group';
        END IF;

        candidate := base;

        IF EXISTS (SELECT 1 FROM groups WHERE slug = candidate AND id <> broken.id) THEN
          candidate := rtrim(left(base, 246), '-') || '-' || left(broken.id::text, 8);
        END IF;

        IF EXISTS (SELECT 1 FROM groups WHERE slug = candidate AND id <> broken.id) THEN
          candidate := rtrim(left(base, 218), '-') || '-' || broken.id::text;
        END IF;

        UPDATE groups
        SET slug = candidate, updated_at = (now() AT TIME ZONE 'utc')
        WHERE id = broken.id;
      END LOOP;
    END
    $$;
    """
  end
end
