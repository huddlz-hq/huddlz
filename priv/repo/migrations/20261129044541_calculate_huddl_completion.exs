defmodule Huddlz.Repo.Migrations.CalculateHuddlCompletion do
  @moduledoc """
  A huddl is over when its end time passes; nothing is stored when it happens.

  The `completed` lifecycle state and `completed_at` go away. The job that
  wrote them had failed on every run since 2026-09-12, so huddlz that ended
  after that date are stored as `published` already and the ones that ended
  before it are stored as `completed`. Both now mean the same thing.
  """

  use Ecto.Migration

  def up do
    # Join suggestions are now due a day after `ends_at` instead of a day
    # after `completed_at`. Without this, every huddl that ended while the
    # completion job was failing would become due at once, and people would
    # be emailed about huddlz from months ago. As when the suggestion first
    # shipped, it is only for huddlz that end from here on.
    execute("""
    UPDATE huddlz
    SET join_suggestions_sent_at = now()
    WHERE join_suggestions_sent_at IS NULL
      AND ends_at <= now()
      AND lifecycle_state IN ('published', 'completed')
    """)

    drop_if_exists constraint(:huddlz, :huddlz_valid_lifecycle_state)

    execute("UPDATE huddlz SET lifecycle_state = 'published' WHERE lifecycle_state = 'completed'")

    create constraint(:huddlz, :huddlz_valid_lifecycle_state,
             check: """
               lifecycle_state IN ('draft', 'published', 'cancelled')
             """
           )

    alter table(:huddlz) do
      remove :completed_at
    end

    # The completion scheduler and worker modules no longer exist.
    execute("""
    DELETE FROM oban_jobs
    WHERE worker IN (
      'Huddlz.Communities.Workers.CompleteHuddl',
      'Huddlz.Communities.Workers.CompleteHuddlScheduler'
    )
    """)
  end

  # Which huddlz had been stored as completed is not kept, so going back
  # restores the column and the wider constraint and leaves every row as it is.
  def down do
    drop_if_exists constraint(:huddlz, :huddlz_valid_lifecycle_state)

    create constraint(:huddlz, :huddlz_valid_lifecycle_state,
             check: """
               lifecycle_state IN ('draft', 'published', 'cancelled', 'completed')
             """
           )

    alter table(:huddlz) do
      add :completed_at, :utc_datetime_usec
    end
  end
end
