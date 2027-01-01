defmodule Huddlz.Accounts.ProfilePicture do
  @moduledoc """
  Profile picture resource for storing user avatars.

  The current profile picture for a user is determined by the most recent
  record by `inserted_at`. Old pictures remain in the database until cleaned
  up by a background job.
  """

  alias Huddlz.Storage.ProfilePictures

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Accounts,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    data_layer: AshPostgres.DataLayer,
    extensions: [AshOban, AshJsonApi.Resource, AshGraphql.Resource],
    fragments: [Huddlz.Audit.Trail, Huddlz.Storage.PictureRecord]

  graphql do
    type :profile_picture

    mutations do
      create :upload_profile_picture, :upload
    end
  end

  json_api do
    type "profile_picture"

    routes do
      base "/profile_pictures"

      post :upload, route: "/upload"
    end
  end

  postgres do
    table "profile_pictures"
    repo Huddlz.Repo

    custom_indexes do
      index [:thumbnail_path]
      index [:user_id, :inserted_at]
    end
  end

  oban do
    triggers do
      trigger :cleanup_storage do
        action :hard_delete
        # No scheduler - triggered immediately via run_oban_trigger
        scheduler_cron false
        queue :profile_picture_cleanup
        max_attempts 3
        backoff :exponential
        log_final_error? true
        worker_module_name Huddlz.Workers.ProfilePictureCleanup
      end
    end
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      change {Huddlz.Accounts.AccountLifecycleLock, participants: [:user_id]}
      description "Upload a new profile picture for a user"
      primary? true
      accept [:filename, :content_type, :size_bytes, :storage_path, :thumbnail_path, :user_id]
    end

    create :replace do
      change {Huddlz.Accounts.AccountLifecycleLock, participants: [:user_id]}
      description "Create a profile picture and retire the user's previous pictures"
      accept [:filename, :content_type, :size_bytes, :storage_path, :thumbnail_path, :user_id]

      change Huddlz.Accounts.ProfilePicture.Changes.SoftDeletePrevious
    end

    create :upload do
      change {Huddlz.Accounts.AccountLifecycleLock, participants: [:actor]}
      description "Upload a profile picture for the current actor from multipart bytes"
      accept []

      argument :file, Ash.Type.File do
        allow_nil? false
      end

      change relate_actor(:user)

      change {Huddlz.Storage.Changes.PersistUpload,
              storage_module: ProfilePictures, parent_arg: :user_id}
    end

    read :get_current_for_user do
      description "Get the current (most recent) profile picture for a user"
      get? true

      argument :user_id, :uuid do
        allow_nil? false
      end

      filter expr(user_id == ^arg(:user_id) and is_nil(deleted_at))
      prepare build(sort: [inserted_at: :desc], limit: 1)
    end

    read :list_for_user do
      description "Get all non-deleted profile pictures for a user"

      argument :user_id, :uuid do
        allow_nil? false
      end

      filter expr(user_id == ^arg(:user_id) and is_nil(deleted_at))
      prepare build(sort: [inserted_at: :desc])
    end

    update :soft_delete do
      description "Soft-delete a profile picture and trigger cleanup job"
      accept []
      change set_attribute(:deleted_at, &DateTime.utc_now/0)
      change run_oban_trigger(:cleanup_storage)
    end

    destroy :hard_delete do
      change Huddlz.Audit.MarkAutomatic
      description "Hard-delete a profile picture and remove from storage"
      require_atomic? false

      change Huddlz.Storage.Changes.DeleteStoredFiles
    end
  end

  policies do
    # Users can upload pictures for themselves via the API
    policy action(:upload) do
      description "Authenticated actors can upload their own profile picture"
      authorize_if actor_present()
    end

    # Users can upload pictures for themselves
    policy action([:create, :replace]) do
      description "Users can only upload profile pictures for themselves"
      authorize_if Huddlz.Accounts.ProfilePicture.Checks.IsOwnPicture
    end

    # Anyone can read profile pictures (they're public)
    policy action_type(:read) do
      authorize_if always()
    end

    # Users can destroy their own pictures
    policy action(:destroy) do
      description "Users can only delete their own profile pictures"
      authorize_if relates_to_actor_via(:user)
    end

    # Users can soft-delete their own pictures
    policy action(:soft_delete) do
      description "Users can only soft-delete their own profile pictures"
      authorize_if relates_to_actor_via(:user)
    end

    # Hard delete is only called by Oban workers (no actor)
    policy action(:hard_delete) do
      description "Hard delete is called by background jobs"
      authorize_if always()
    end
  end

  pub_sub do
    module Phoenix.PubSub
    name Huddlz.PubSub
    prefix "user"
    transform fn notification -> {:account_changed, notification.data.user_id} end

    publish_all :create, [:user_id]
    publish_all :update, [:user_id]
  end

  attributes do
    attribute :thumbnail_path, :string do
      public? true
      description "Path to the resized thumbnail in storage"
    end

    attribute :deleted_at, :utc_datetime_usec do
      description "Timestamp when the picture was soft-deleted"
    end
  end

  relationships do
    belongs_to :user, Huddlz.Accounts.User do
      allow_nil? false
    end
  end
end
