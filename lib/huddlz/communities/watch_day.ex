defmodule Huddlz.Communities.WatchDay do
  @moduledoc """
  One row per person per UTC day on which they opened their Neighborhood
  watch, so the admin overview can say how many people use it (ADR-0014).
  It does not say which groups they watch, or when in the day they came.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Communities,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "watch_days"
    repo Huddlz.Repo

    references do
      reference :user, on_delete: :delete
    end

    custom_indexes do
      index [:day]
    end
  end

  actions do
    defaults [:read, :destroy]

    create :record do
      description "Mark the actor as having opened the page that day. A second mark changes nothing."
      accept [:day]
      upsert? true
      upsert_identity :one_per_day

      change relate_actor(:user)
    end
  end

  policies do
    policy action(:record) do
      authorize_if actor_present()
    end

    policy action(:read) do
      description "Only administrators count them"
      authorize_if actor_attribute_equals(:role, :admin)
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :day, :date, allow_nil?: false
  end

  relationships do
    belongs_to :user, Huddlz.Accounts.User, allow_nil?: false
  end

  identities do
    identity :one_per_day, [:user_id, :day]
  end
end
