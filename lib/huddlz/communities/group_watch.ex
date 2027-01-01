defmodule Huddlz.Communities.GroupWatch do
  @moduledoc """
  One person keeping an eye on a public group they have not joined. It is
  theirs alone: nobody else can read it, the group's organizers included.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Communities,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    fragments: [Huddlz.Accounts.ConfirmedWrites]

  postgres do
    table "group_watches"
    repo Huddlz.Repo

    references do
      reference :group, on_delete: :delete
      reference :user, on_delete: :delete
    end

    custom_indexes do
      index [:user_id]
    end
  end

  actions do
    defaults [:read, :destroy]

    create :watch do
      argument :group_id, :uuid, allow_nil?: false

      upsert? true
      upsert_identity :unique_group_user

      change manage_relationship(:group_id, :group, type: :append)
      change relate_actor(:user)
    end

    read :current do
      description "The actor's watches on groups they can still see and have not joined, newest first."

      filter expr(
               group.is_public and is_nil(group.archived_at) and
                 not exists(group.group_members, user_id == ^actor(:id))
             )

      prepare build(sort: [inserted_at: :desc])
    end
  end

  policies do
    policy action(:watch) do
      authorize_if Huddlz.Communities.GroupMember.Checks.PublicGroup
    end

    policy action_type([:read, :destroy]) do
      description "Only your own watches"
      authorize_if relates_to_actor_via(:user)
    end
  end

  attributes do
    uuid_primary_key :id
    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :group, Huddlz.Communities.Group, allow_nil?: false
    belongs_to :user, Huddlz.Accounts.User, allow_nil?: false
  end

  identities do
    identity :unique_group_user, [:group_id, :user_id]
  end
end
