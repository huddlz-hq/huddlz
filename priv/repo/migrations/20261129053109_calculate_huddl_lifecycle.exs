defmodule Huddlz.Repo.Migrations.CalculateHuddlLifecycle do
  @moduledoc """
  Draft, published and cancelled are read from `published_at` and
  `cancelled_at`; the `lifecycle_state` column that repeated them goes away.
  """

  use Ecto.Migration

  def up do
    # The column was what the app acted on, so wherever a timestamp disagrees
    # with it the timestamp is brought into line before the column is dropped.
    execute("""
    UPDATE huddlz SET published_at = inserted_at
    WHERE lifecycle_state IN ('published', 'cancelled') AND published_at IS NULL
    """)

    execute("""
    UPDATE huddlz SET cancelled_at = updated_at
    WHERE lifecycle_state = 'cancelled' AND cancelled_at IS NULL
    """)

    execute("""
    UPDATE huddlz SET published_at = NULL, published_by_id = NULL
    WHERE lifecycle_state = 'draft' AND published_at IS NOT NULL
    """)

    execute("""
    UPDATE huddlz SET cancelled_at = NULL, cancelled_by_id = NULL
    WHERE lifecycle_state <> 'cancelled' AND cancelled_at IS NOT NULL
    """)

    drop_if_exists constraint(:huddlz, :huddlz_valid_lifecycle_state)

    drop_if_exists index(:huddlz, [:lifecycle_state, :ends_at],
                     name: "huddlz_lifecycle_state_ends_at_index"
                   )

    alter table(:huddlz) do
      remove :lifecycle_state
    end

    create index(:huddlz, [:ends_at],
             name: "huddlz_held_ends_at_index",
             where: "published_at IS NOT NULL AND cancelled_at IS NULL"
           )
  end

  def down do
    drop_if_exists index(:huddlz, [:ends_at], name: "huddlz_held_ends_at_index")

    alter table(:huddlz) do
      add :lifecycle_state, :text, null: false, default: "published"
    end

    execute("""
    UPDATE huddlz SET lifecycle_state = CASE
      WHEN cancelled_at IS NOT NULL THEN 'cancelled'
      WHEN published_at IS NULL THEN 'draft'
      ELSE 'published'
    END
    """)

    create index(:huddlz, [:lifecycle_state, :ends_at],
             name: "huddlz_lifecycle_state_ends_at_index"
           )

    create constraint(:huddlz, :huddlz_valid_lifecycle_state,
             check: """
               lifecycle_state IN ('draft', 'published', 'cancelled')
             """
           )
  end
end
