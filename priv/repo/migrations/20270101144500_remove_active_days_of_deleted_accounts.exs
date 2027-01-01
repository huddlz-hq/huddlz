defmodule Huddlz.Repo.Migrations.RemoveActiveDaysOfDeletedAccounts do
  use Ecto.Migration

  # Deleting an account left its active days behind, though ADR-0005 says
  # they go with it. It removes them from now on; these are the ones it left.
  def up do
    execute """
    DELETE FROM active_days
    USING users
    WHERE users.id = active_days.user_id AND users.deleted_at IS NOT NULL
    """
  end

  def down, do: :ok
end
