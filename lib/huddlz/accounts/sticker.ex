defmodule Huddlz.Accounts.Sticker do
  @moduledoc """
  A sticker a person has earned: the `number`th huddl, group, year or whatever
  `measure` counts. Kept for good, so leaving a group or deleting an old huddl
  takes nothing back. Only the person themselves can read theirs.

  `Huddlz.Accounts.Stickers` decides what is earned and when.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Accounts,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Huddlz.Accounts.Stickers.Ladder

  postgres do
    table "stickers"
    repo Huddlz.Repo

    references do
      reference :user, on_delete: :delete
    end
  end

  actions do
    defaults [:read, :destroy]

    create :award do
      description "System-only: give a person a sticker. One they already have stays as it is and isn't returned."
      accept [:user_id, :measure, :number, :year, :earned_at]
      upsert? true
      upsert_identity :one_of_each
      upsert_fields []
      upsert_condition expr(false)
    end
  end

  policies do
    # System-driven award and destroy run with authorize?: false.
    policy action([:award, :destroy]) do
      forbid_if always()
    end

    policy action_type(:read) do
      authorize_if relates_to_actor_via(:user)
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :measure, :atom do
      allow_nil? false
      constraints one_of: Ladder.measures()
    end

    attribute :number, :integer, allow_nil?: false

    attribute :year, :integer do
      description "The calendar year it was earned in, for the stickers that start over every January."
    end

    attribute :earned_at, :utc_datetime_usec, allow_nil?: false
  end

  relationships do
    belongs_to :user, Huddlz.Accounts.User, allow_nil?: false
  end

  identities do
    identity :one_of_each, [:user_id, :measure, :number, :year], nils_distinct?: false
  end
end
