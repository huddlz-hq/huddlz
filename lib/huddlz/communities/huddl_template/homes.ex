defmodule Huddlz.Communities.HuddlTemplate.Homes do
  @moduledoc """
  Gives a recurring series written without a group its home.

  Every series this release starts names its group. A release rolls out a
  server at a time, though, and a server still running the one before starts
  series the old way, with no group. Until such a series has a home no huddl
  reads it, so it is settled the first time any series is read (see
  `Huddlz.Communities.HuddlTemplate.Preparations.SettleHomes`).

  The rule is the migration's (`GiveHuddlTemplatesAHomeGroup`): a series'
  home is the group of the huddl the audit history shows starting it, and
  where the history does not reach back that far, the group holding most of
  its huddlz. A series left without a home (the group that started it is
  gone) is removed, which leaves any huddl still naming it a one-off.

  Temporary. Once no server older than this release is running, nothing
  writes a series without a group and this module and its preparation can go.
  """

  alias Huddlz.Repo

  @unsettled "SELECT EXISTS (SELECT 1 FROM huddl_templates WHERE group_id IS NULL)"

  # One statement, so one snapshot: a series committed while it runs is left
  # for the next read instead of being taken for one with no home. A row one
  # statement both updates and deletes keeps only the update, so only series
  # that get a home are updated.
  @settle """
  WITH homeless AS (
    SELECT id FROM huddl_templates WHERE group_id IS NULL
  ),
  carrier AS (
    SELECT h.id, h.huddl_template_id AS template_id, h.group_id, h.inserted_at
    FROM huddlz AS h
    JOIN homeless ON homeless.id = h.huddl_template_id
  ),
  created AS (
    SELECT DISTINCT ON (v.version_source_id)
      v.version_source_id AS huddl_id,
      v.changes->>'huddl_template_id' AS template_id,
      v.changes->>'group_id' AS group_id,
      v.version_inserted_at AS recorded_at
    FROM huddlz_versions AS v
    WHERE v.version_action_type = 'create'
      AND v.changes ? 'huddl_template_id'
      AND (
        v.version_source_id IN (SELECT id FROM carrier)
        OR v.changes->>'huddl_template_id' IN (SELECT id::text FROM homeless)
      )
    ORDER BY v.version_source_id, v.version_inserted_at ASC, v.id ASC
  ),
  started AS (
    SELECT DISTINCT ON (c.template_id) c.template_id, c.group_id, c.recorded_at
    FROM created AS c
    WHERE c.template_id IS NOT NULL
      AND c.group_id IS NOT NULL
    ORDER BY c.template_id, c.recorded_at ASC, c.huddl_id ASC
  ),
  member AS (
    SELECT carrier.*, c.huddl_id IS NOT NULL AS recorded
    FROM carrier
    LEFT JOIN created AS c ON c.huddl_id = carrier.id
    WHERE c.huddl_id IS NULL OR c.template_id = carrier.template_id::text
  ),
  unrecorded AS (
    SELECT template_id, min(inserted_at) AS first_added
    FROM member
    WHERE NOT recorded
    GROUP BY template_id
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
  home AS (
    SELECT
      homeless.id AS template_id,
      CASE
        WHEN started.template_id IS NOT NULL
          AND (unrecorded.first_added IS NULL OR unrecorded.first_added > started.recorded_at)
        THEN (SELECT g.id FROM groups AS g WHERE g.id = started.group_id::uuid)
        ELSE largest_group.group_id
      END AS group_id
    FROM homeless
    LEFT JOIN started ON started.template_id = homeless.id::text
    LEFT JOIN unrecorded ON unrecorded.template_id = homeless.id
    LEFT JOIN largest_group ON largest_group.template_id = homeless.id
  ),
  settled AS (
    UPDATE huddl_templates AS t
    SET group_id = home.group_id
    FROM home
    WHERE t.id = home.template_id
      AND home.group_id IS NOT NULL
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
