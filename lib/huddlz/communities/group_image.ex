defmodule Huddlz.Communities.GroupImage do
  @moduledoc """
  Group image resource for storing group banners/cover images.

  The current image for a group is determined by the most recent
  record by `inserted_at`. Old images remain in the database until cleaned
  up by a background job.
  """

  alias Huddlz.Storage.GroupImages

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Communities,
    authorizers: [Ash.Policy.Authorizer],
    data_layer: AshPostgres.DataLayer,
    extensions: [AshOban, AshJsonApi.Resource, AshGraphql.Resource],
    fragments: [
      Huddlz.Audit.Trail,
      Huddlz.Storage.PictureRecord,
      Huddlz.Communities.CoverImage
    ]

  graphql do
    type :group_image

    mutations do
      create :upload_group_image, :upload
    end
  end

  json_api do
    type "group_image"

    routes do
      base "/group_images"

      post :upload, route: "/upload"
    end
  end

  oban do
    triggers do
      trigger :cleanup_storage do
        action :hard_delete
        # No scheduler - triggered immediately via run_oban_trigger
        scheduler_cron false
        queue :group_image_cleanup
        max_attempts 3
        backoff :exponential
        log_final_error? true
        worker_module_name Huddlz.Workers.GroupImageCleanup
      end

      trigger :cleanup_orphaned_images do
        action :cleanup_orphaned
        # Run every hour to clean up pending images older than 24 hours
        scheduler_cron "0 * * * *"
        queue :group_image_cleanup
        read_action :orphaned_pending
        worker_module_name Huddlz.Workers.GroupImageOrphanedCleanup
        scheduler_module_name Huddlz.Workers.GroupImageOrphanedCleanupScheduler
      end
    end
  end

  postgres do
    table "group_images"
    repo Huddlz.Repo

    references do
      reference :group, on_delete: :delete
    end

    custom_indexes do
      index [:thumbnail_path]
      index [:group_id, :inserted_at]
    end
  end

  actions do
    defaults [:read]

    create :create do
      change Huddlz.Communities.Changes.RequireActiveGroup
      description "Upload a new image for a group"
      primary? true
      accept [:filename, :content_type, :size_bytes, :storage_path, :thumbnail_path, :group_id]
    end

    create :upload do
      change Huddlz.Communities.Changes.RequireActiveGroup
      description "Upload an image for a group from multipart bytes"
      accept [:group_id]

      argument :file, Ash.Type.File do
        allow_nil? false
      end

      change {Huddlz.Storage.Changes.PersistUpload,
              storage_module: GroupImages, parent_arg: :group_id}
    end

    create :create_pending do
      change Huddlz.Communities.Changes.RequireActiveGroup
      description "Create a pending image during eager upload (group_id = nil)"
      accept [:filename, :content_type, :size_bytes, :storage_path, :thumbnail_path]
      # New groups do not have an id yet. Edit uploads are scoped to their group.
      argument :group_id, :uuid
      change set_attribute(:pending_group_id, arg(:group_id))
      change set_attribute(:uploaded_by_id, actor(:id))
    end

    read :get_current_for_group do
      description "Get the current (most recent) image for a group"
      get? true

      argument :group_id, :uuid do
        allow_nil? false
      end

      filter expr(group_id == ^arg(:group_id) and is_nil(deleted_at))
      prepare build(sort: [inserted_at: :desc], limit: 1)
    end

    read :list_for_group do
      description "Get all non-deleted images for a group"

      argument :group_id, :uuid do
        allow_nil? false
      end

      filter expr(group_id == ^arg(:group_id) and is_nil(deleted_at))
      prepare build(sort: [inserted_at: :desc])
    end

    update :soft_delete do
      require_atomic? false
      change Huddlz.Communities.Changes.RequireActiveGroup
      description "Soft-delete a group image and trigger cleanup job"
      accept []
      # A stale discard of a pending upload must not retire a cover that has since been saved.
      change filter(expr(is_nil(deleted_at)))
      change filter(expr(is_nil(group_id))), where: [attributes_absent(:group_id)]
      change set_attribute(:deleted_at, &DateTime.utc_now/0)
      change run_oban_trigger(:cleanup_storage)
    end

    destroy :hard_delete do
      change Huddlz.Audit.MarkAutomatic
      description "Hard-delete a group image and remove from storage"
      require_atomic? false
      change Huddlz.Storage.Changes.DeleteStoredFiles
    end

    update :assign_to_group do
      require_atomic? false
      change Huddlz.Communities.Changes.RequireActiveGroup
      description "Assign a pending image to a group"

      argument :group_id, :uuid do
        allow_nil? false
      end

      validate attributes_absent(:group_id),
        message: "can only assign unassigned images"

      change filter(
               expr(is_nil(group_id) and is_nil(deleted_at) and uploaded_by_id == ^actor(:id))
             )

      change filter(expr(is_nil(pending_group_id) or pending_group_id == ^arg(:group_id)))
      change set_attribute(:group_id, arg(:group_id))
    end

    read :orphaned_pending do
      description "Find pending images (no group_id) older than 24 hours"
      filter expr(is_nil(group_id) and inserted_at < ago(24, :hour))
      pagination keyset?: true
    end
  end

  policies do
    # Group owners can upload images for their groups
    # Note: create needs custom check since relationship isn't loaded yet
    policy action(:create) do
      description "Only group owners can upload images for their groups"
      authorize_if {Huddlz.Communities.Checks.HoldsGroupRole, role: :owner, via: :group_id}
    end

    policy action(:upload) do
      description "Only group owners can upload images for their groups"
      authorize_if {Huddlz.Communities.Checks.HoldsGroupRole, role: :owner, via: :group_id}
    end

    policy action(:create_pending) do
      description "Signed-in users can prepare a new group cover or edit a group they own"
      forbid_unless actor_present()
      authorize_if expr(is_nil(^arg(:group_id)))
      authorize_if {Huddlz.Communities.Checks.HoldsGroupRole, role: :owner, via: :group_id}
    end

    # Group owners can assign pending images to their groups
    policy action(:assign_to_group) do
      description "Only group owners can assign images to their groups"
      authorize_if {Huddlz.Communities.Checks.HoldsGroupRole, role: :owner, via: :group_id}
    end

    # Assigned images follow their group's visibility; pending uploads have no group yet.
    policy action_type(:read) do
      authorize_if expr(is_nil(group_id))
      authorize_if expr(group.is_public == true and is_nil(group.archived_at))
      authorize_if relates_to_actor_via([:group, :members])
    end

    policy action(:soft_delete) do
      description "Uploaders can discard pending covers; authorized editors can remove saved covers"
      forbid_unless actor_present()
      authorize_if expr(is_nil(group_id) and uploaded_by_id == ^actor(:id))
      authorize_if relates_to_actor_via([:group, :owner])
    end
  end

  attributes do
    attribute :pending_group_id, :uuid

    attribute :thumbnail_path, :string do
      allow_nil? true
      public? true
      description "Path to the resized thumbnail (1280x720) in storage"
    end
  end

  relationships do
    belongs_to :group, Huddlz.Communities.Group do
      read_action :read_with_archived
      attribute_type :uuid
      # Allow nil for pending images (not yet assigned to a group)
      allow_nil? true
      public? true
    end
  end
end
