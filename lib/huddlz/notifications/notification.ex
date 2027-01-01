defmodule Huddlz.Notifications.Notification do
  @moduledoc """
  Persistent in-app notification record.

  Created from `Huddlz.Notifications.deliver/3` whenever a trigger fires
  for a user. Backs the Updates tab on `/me`. Email pref affects email
  delivery only — every triggered notification is recorded here so the
  in-app feed is canonical.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Notifications,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub]

  postgres do
    table "notifications"
    repo Huddlz.Repo

    references do
      reference :user, on_delete: :delete
    end

    custom_indexes do
      index [:user_id, :inserted_at]
      index [:user_id, :read_at]
    end
  end

  actions do
    defaults [:read]

    # Keep the primary read free of display hooks so mark_all_read can use an
    # atomic update. All inbox reads resolve attribution through these actions.
    read :get_for_user do
      prepare Huddlz.Notifications.Notification.Preparations.ResolveAttribution
    end

    create :create do
      description "System-only: persist a triggered notification for a user."

      accept [:trigger, :payload, :title, :description, :source_url, :read_at]

      argument :user_id, :uuid do
        allow_nil? false
      end

      change manage_relationship(:user_id, :user, type: :append)
    end

    read :for_user do
      description "List the actor's notifications, newest first."

      filter expr(user_id == ^actor(:id))
      prepare Huddlz.Notifications.Notification.Preparations.ResolveAttribution
      prepare build(sort: [inserted_at: :desc])

      pagination keyset?: true,
                 offset?: true,
                 countable: true,
                 required?: false,
                 default_limit: 20
    end

    update :mark_read do
      description "Mark a notification as read. No-op if already read."
      require_atomic? false

      change fn changeset, _ctx ->
        case Ash.Changeset.get_attribute(changeset, :read_at) do
          nil -> Ash.Changeset.change_attribute(changeset, :read_at, DateTime.utc_now())
          _ -> changeset
        end
      end
    end

    update :mark_unread do
      description "Clear the read marker on a notification."
      change set_attribute(:read_at, nil)
    end

    update :mark_all_read do
      description """
      Bulk-mark notifications as read. Used via `Ash.bulk_update` against a
      query scoped by the actor (`user_id == ^actor(:id) and is_nil(read_at)`)
      so the entire inbox is cleared in a single SQL UPDATE rather than one
      round-trip per row.
      """

      change set_attribute(:read_at, &DateTime.utc_now/0)
    end

    destroy :destroy do
      description "System-only: remove notifications when an account is deleted."
    end
  end

  policies do
    # System-driven create and destroy run with authorize?: false.
    policy action([:create, :destroy]) do
      forbid_if always()
    end

    policy action(:for_user) do
      authorize_if actor_present()
    end

    policy action_type([:update]) do
      authorize_if relates_to_actor_via(:user)
    end

    policy action([:read, :get_for_user]) do
      description "Default read; restricted to the row's owner. User-facing reads use :for_user."
      authorize_if relates_to_actor_via(:user)
    end
  end

  # The person's open pages count again. They're told once the change that raised the
  # notification is saved, as long as the transaction around it is Ash's.
  pub_sub do
    module Phoenix.PubSub
    name Huddlz.PubSub
    prefix "notifications:unread"

    transform fn notification ->
      Huddlz.Notifications.unread_changed(notification.data.user_id)
    end

    publish :create, [:user_id]
    publish :mark_read, [:user_id]
    publish :mark_unread, [:user_id]
  end

  attributes do
    uuid_primary_key :id

    create_timestamp :inserted_at

    attribute :trigger, :string do
      allow_nil? false
      public? true
      description "Trigger code (e.g., \"rsvp_confirmation\") from Huddlz.Notifications.Triggers."
    end

    attribute :payload, :map do
      allow_nil? false
      default %{}
      public? true
    end

    attribute :title, :string do
      allow_nil? false
      public? true
    end

    attribute :description, :string do
      public? true
    end

    attribute :source_url, :string do
      public? true
      description "Path within the app this notification points to, e.g. /groups/foo/huddlz/<id>."
    end

    attribute :read_at, :utc_datetime_usec do
      public? true
      description "Set when the user marks the notification as read; nil = unread."
    end
  end

  relationships do
    belongs_to :user, Huddlz.Accounts.User do
      allow_nil? false
    end
  end
end
