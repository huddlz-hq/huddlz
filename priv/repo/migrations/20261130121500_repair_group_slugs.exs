defmodule Huddlz.Repo.Migrations.RepairGroupSlugs do
  @moduledoc """
  Rewrites group slugs that break the slug rule, once, for the slugs stored
  before the rule was enforced. `Huddlz.Communities.Group.SlugRepair` holds
  the repair and describes it.

  Not wrapped in a transaction: each group is settled by a statement of its
  own, so no row stays locked while the next one is handled.
  """

  use Ecto.Migration

  @disable_ddl_transaction true

  def up, do: Huddlz.Communities.Group.SlugRepair.run(repo())

  # The old slugs are not kept.
  def down, do: :ok
end
