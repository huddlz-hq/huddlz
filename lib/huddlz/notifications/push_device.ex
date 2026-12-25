defmodule Huddlz.Notifications.PushDevice do
  @moduledoc """
  A phone signed in to the huddlz app with notifications on.

  The app registers on every launch while notifications are on, because the
  platform may issue a new token at any time, and removes the phone when the
  person turns notifications off or signs out. A phone belongs to whoever
  registered it last: when someone else signs in on it, it moves to them.

  A phone is only ever registered by a person signed in on it, so an API key
  cannot add one. `Huddlz.Accounts.User.Changes.ForgetPushDevices` drops a
  person's phones whenever all their sessions end, and a phone the platform
  reports gone is dropped by `Huddlz.Notifications.PushWorker`.

  The token is what lets a server reach the phone. It is never returned.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Notifications,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshJsonApi.Resource]

  json_api do
    type "push_device"

    routes do
      base "/push_devices"

      post :register
      delete :unregister
    end
  end

  postgres do
    table "push_devices"
    repo Huddlz.Repo

    references do
      reference :user, on_delete: :delete
    end

    custom_indexes do
      index [:user_id]
    end
  end

  actions do
    defaults [:read]

    create :register do
      description """
      Send the actor's notifications to this phone. Registering a phone again
      refreshes it, and one registered to someone else moves to the actor.
      """

      accept [:platform, :token, :environment]

      change Huddlz.Notifications.PushDevice.Changes.HoldAccount
      change relate_actor(:user, allow_nil?: true)
      change set_attribute(:registered_at, &DateTime.utc_now/0)
      change Huddlz.Notifications.PushDevice.Changes.KeepRecent

      upsert? true
      upsert_identity :token
      upsert_fields [:user_id, :environment, :registered_at]
    end

    destroy :unregister do
      description "Stop sending the actor's notifications to this phone"
      primary? true
    end
  end

  policies do
    policy AshAuthentication.Checks.UsingApiKey do
      description "A phone is registered by the person signed in on it, not by a key"
      access_type :strict
      forbid_if always()
    end

    policy action(:register) do
      forbid_if Huddlz.Accounts.Checks.ImpersonatedActor
      authorize_if actor_present()
    end

    policy action_type([:read, :destroy]) do
      description "People see and remove only their own phones"
      authorize_if expr(user_id == ^actor(:id))
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :platform, :atom do
      description "The push service the token belongs to"
      allow_nil? false
      public? true
      constraints one_of: [:ios]
    end

    attribute :token, :string do
      description "The token the platform gave the app, as lowercase hexadecimal"
      allow_nil? false
      sensitive? true
      # It becomes part of a URL when a push is sent.
      constraints match: ~r/\A[0-9a-f]+\z/, max_length: 1000
    end

    attribute :environment, :atom do
      description "Apple's sandbox for Debug builds; production for Release builds, as on TestFlight and the App Store"
      allow_nil? false
      public? true
      default :production
      constraints one_of: [:production, :sandbox]
    end

    attribute :registered_at, :utc_datetime_usec do
      description "When the app last confirmed this token"
      allow_nil? false
    end

    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :user, Huddlz.Accounts.User do
      allow_nil? false
    end
  end

  identities do
    identity :token, [:token]
  end
end
