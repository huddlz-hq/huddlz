defmodule Huddlz.Repo.Migrations.RepairGroupSlugs do
  @moduledoc """
  Rewrites group slugs that break the slug rule: lowercase letters, digits
  and hyphens only, 1 to 255 characters, and not "new".

  A broken slug is lowercased, every run of other characters becomes one
  hyphen, hyphens at either end are dropped and the result is cut to 255
  characters; a slug with nothing left becomes "group". "new" counts as
  broken and is never given out: it is the address of the page that creates
  a group. If another group already has the slug, the first eight characters
  of the group's id are appended, then its whole id, then the id and a
  counter until one is free. Rows are handled oldest first, so the outcome
  depends only on the data, and a second run finds nothing to change.

  Writes to groups wait while it runs. `Huddlz.Communities.Group.SlugRepair`
  holds the same statement for the scheduled job that catches slugs written
  by servers of the previous release while a deploy rolls out.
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
      attempt integer;
    BEGIN
      IF NOT EXISTS (
        SELECT 1 FROM groups
        WHERE slug !~ '^[a-z0-9-]+$' OR char_length(slug) > 255 OR slug = 'new'
      ) THEN
        RETURN;
      END IF;

      -- Writers wait while slugs are settled, so an owner's own edit is never
      -- overwritten and a candidate is never claimed in between. Readers are
      -- not held up.
      LOCK TABLE groups IN SHARE ROW EXCLUSIVE MODE;

      FOR broken IN
        SELECT id, slug FROM groups
        WHERE slug !~ '^[a-z0-9-]+$' OR char_length(slug) > 255 OR slug = 'new'
        ORDER BY created_at, id
      LOOP
        base := btrim(regexp_replace(lower(broken.slug), '[^a-z0-9]+', '-', 'g'), '-');
        base := rtrim(left(base, 255), '-');

        IF base = '' THEN
          base := 'group';
        END IF;

        candidate := base;
        attempt := 0;

        -- "new" is the address of the page that creates a group.
        WHILE candidate = 'new'
          OR EXISTS (SELECT 1 FROM groups WHERE slug = candidate AND id <> broken.id)
        LOOP
          attempt := attempt + 1;

          IF attempt = 1 THEN
            candidate := rtrim(left(base, 246), '-') || '-' || left(broken.id::text, 8);
          ELSIF attempt = 2 THEN
            candidate := rtrim(left(base, 218), '-') || '-' || broken.id::text;
          ELSE
            candidate :=
              rtrim(left(base, 207), '-') || '-' || broken.id::text || '-' || attempt::text;
          END IF;
        END LOOP;

        UPDATE groups
        SET slug = candidate, updated_at = (now() AT TIME ZONE 'utc')
        WHERE id = broken.id;
      END LOOP;
    END
    $$;
    """
  end
end
