defmodule Huddlz.Accounts.OutsideFeedback do
  @moduledoc """
  What one person thinks of Outside while it is being tried out: whether they
  like it, and what they would change. One answer each, and the last one
  counts. Only they and huddlz staff can read it.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Accounts,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    fragments: [Huddlz.Accounts.ConfirmedWrites]

  postgres do
    table "outside_feedback"
    repo Huddlz.Repo

    references do
      reference :user, on_delete: :delete
    end
  end

  actions do
    defaults [:read, :destroy]

    create :give do
      accept [:likes, :words]

      upsert? true
      upsert_identity :one_per_person

      change relate_actor(:user)
    end
  end

  policies do
    policy action(:give) do
      forbid_if Huddlz.Accounts.Checks.ImpersonatedActor
      authorize_if actor_present()
    end

    policy action_type(:read) do
      authorize_if relates_to_actor_via(:user)
      authorize_if actor_attribute_equals(:role, :admin)
    end

    policy action_type(:destroy) do
      description "Only with the account it belongs to"
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :likes, :boolean, allow_nil?: false

    attribute :words, :string do
      description "What they would change, in their own words"
      constraints max_length: 1000
    end

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :user, Huddlz.Accounts.User do
      allow_nil? false
      read_action :read_for_others
    end
  end

  identities do
    identity :one_per_person, [:user_id]
  end
end
