defmodule Huddlz.Outside.Character do
  @moduledoc """
  The person someone is when they walk around Outside. Only they can read it.
  Other people see its look on the waves they leave, without a name.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Outside,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    fragments: [Huddlz.Accounts.ConfirmedWrites]

  postgres do
    table "outside_characters"
    repo Huddlz.Repo

    references do
      reference :user, on_delete: :delete
    end
  end

  actions do
    defaults [:read, :destroy]

    create :dress do
      accept [:look]

      upsert? true
      upsert_identity :one_per_person

      change relate_actor(:user)
    end
  end

  policies do
    policy action(:dress) do
      forbid_if Huddlz.Accounts.Checks.ImpersonatedActor
      authorize_if actor_present()
    end

    policy action_type(:read) do
      authorize_if relates_to_actor_via(:user)
    end

    policy action_type(:destroy) do
      description "Only with the account it belongs to"
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id
    attribute :look, Huddlz.Outside.Look, allow_nil?: false
    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :user, Huddlz.Accounts.User, allow_nil?: false
  end

  identities do
    identity :one_per_person, [:user_id]
  end
end
