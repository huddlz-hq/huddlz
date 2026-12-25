defmodule Huddlz.Communities.CoverImage do
  @moduledoc """
  What group and huddl covers share: who uploaded a pending cover, when a
  saved one was retired, and the cleanup of covers that were never saved.
  Each resource has its own `:hard_delete`, since the two record it differently.
  """
  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]

  actions do
    destroy :cleanup_orphaned do
      change Huddlz.Audit.MarkAutomatic
      description "Delete orphaned pending image and its storage files"
      require_atomic? false
      change Huddlz.Storage.Changes.DeleteStoredFiles
    end
  end

  policies do
    policy action([:cleanup_orphaned, :orphaned_pending, :hard_delete]) do
      description "Cleanup is called by background jobs"
      authorize_if always()
    end
  end

  attributes do
    attribute :uploaded_by_id, :uuid

    attribute :deleted_at, :utc_datetime_usec do
      description "Timestamp when the image was soft-deleted"
    end
  end
end
