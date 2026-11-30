defmodule Huddlz.Communities.Group.SlugRepair do
  @moduledoc """
  Rewrites group slugs that break the slug rule, once a day.

  The rule is enforced whenever a slug is set, and a migration repaired the
  slugs stored before it. Servers of the previous release keep running for a
  short while after that migration, and a slug they write is not checked.
  This job runs the migration's statement again so such a slug does not
  stay. It finds nothing to do on any other day, and can be removed in a
  later release, together with its line in the Oban crontab.

  The statement is the one in the `repair_group_slugs` migration; a test
  keeps the two identical.
  """
  use Oban.Worker, queue: :default, max_attempts: 3

  @impl Oban.Worker
  def perform(%Oban.Job{}) do
    Huddlz.Repo.query!(sql())
    :ok
  end

  def sql do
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
