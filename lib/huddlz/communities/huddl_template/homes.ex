defmodule Huddlz.Communities.HuddlTemplate.Homes do
  @moduledoc """
  Gives a recurring series written without a group its home.

  Every series this release starts names its group. A release rolls out a
  server at a time, though, and a server still running the one before starts
  series the old way, with no group. Until such a series has a home no huddl
  reads it, so it is settled the first time any series is read (see
  `Huddlz.Communities.HuddlTemplate.Preparations.SettleHomes`).

  The rule is the migration's (`GiveHuddlTemplatesAHomeGroup`): a series'
  home is the group of its first huddl when the audit history holds that
  huddl's creation with the series, and otherwise the group holding most of
  its huddlz. A series none of whose huddlz was created with it is removed,
  which leaves any huddl still naming it a one-off.

  Temporary. Once no server older than this release is running, nothing
  writes a series without a group and this module and its preparation can go.
  """

  alias Huddlz.Repo

  @unsettled "SELECT EXISTS (SELECT 1 FROM huddl_templates WHERE group_id IS NULL)"

  # One statement, so one snapshot: a series committed while it runs is left
  # for the next read instead of being taken for one with no huddlz.
  @settle """
  WITH carrier AS (
    SELECT h.id, h.huddl_template_id AS template_id, h.group_id, h.inserted_at
    FROM huddlz AS h
    JOIN huddl_templates AS t ON t.id = h.huddl_template_id
    WHERE t.group_id IS NULL
  ),
  created AS (
    SELECT DISTINCT ON (v.version_source_id)
      v.version_source_id AS huddl_id,
      v.changes->>'huddl_template_id' AS template_id
    FROM huddlz_versions AS v
    WHERE v.version_action_type = 'create'
      AND v.changes ? 'huddl_template_id'
      AND v.version_source_id IN (SELECT id FROM carrier)
    ORDER BY v.version_source_id, v.version_inserted_at ASC, v.id ASC
  ),
  member AS (
    SELECT
      carrier.*,
      c.huddl_id IS NOT NULL AS created_with_series
    FROM carrier
    LEFT JOIN created AS c ON c.huddl_id = carrier.id
    WHERE c.huddl_id IS NULL OR c.template_id = carrier.template_id::text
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
  ),
  settled AS (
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
    RETURNING t.id
  )
  DELETE FROM huddl_templates AS t
  WHERE t.group_id IS NULL
    AND t.id NOT IN (SELECT id FROM settled)
  """

  @doc """
  Settles every series that has no group. Costs one indexed lookup when there
  is none, which is always once the rollout is over.
  """
  @spec settle() :: :ok
  def settle do
    case Repo.query!(@unsettled) do
      %{rows: [[true]]} -> Repo.query!(@settle)
      %{rows: [[false]]} -> :ok
    end

    :ok
  end
end
