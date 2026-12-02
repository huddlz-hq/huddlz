defmodule Huddlz.Repo.Migrations.BaselineSeriesFailureNotices do
  use Ecto.Migration

  def up do
    # The previous worker already handled final failures. Leave executing jobs
    # eligible in case Lifeline discards an interrupted attempt after deployment.
    execute """
    UPDATE oban_jobs
    SET meta = COALESCE(meta, '{}'::jsonb) || '{"failure_notified": true}'::jsonb
    WHERE worker = 'Huddlz.Communities.Workers.RegenerateRecurringSeries'
      AND state = 'discarded'
    """
  end

  # Notices already handled must stay handled across a rollback and redeploy.
  def down, do: :ok
end
