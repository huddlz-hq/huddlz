defmodule Huddlz.Repo.Migrations.RepairGroupSlugs do
  @moduledoc """
  Rewrites group slugs that break the slug rule, once, for the slugs stored
  before the rule was enforced. `Huddlz.Communities.Group.SlugRepair` holds
  the repair and describes it and its locking.

  Not wrapped in a transaction: the repair opens its own, and gives up
  quickly when the table is busy so that it never holds writers up for long.
  The migration tries again a few times before failing, and can simply be
  run again.
  """

  use Ecto.Migration

  alias Huddlz.Communities.Group.SlugRepair

  @disable_ddl_transaction true

  @attempts 60
  @pause 500

  def up, do: attempt(@attempts)

  # The old slugs are not kept.
  def down, do: :ok

  defp attempt(0), do: raise("the groups table stayed busy; run the migration again")

  defp attempt(left) do
    case SlugRepair.run(repo()) do
      :ok ->
        :ok

      {:error, :busy} ->
        Process.sleep(@pause)
        attempt(left - 1)
    end
  end
end
