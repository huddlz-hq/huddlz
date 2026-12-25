defmodule Huddlz.Communities.CoverImage do
  @moduledoc """
  What group and huddl covers share: who uploaded a pending cover, when a
  saved one was retired, and the background jobs that remove both.
  """
  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]

  actions do
    destroy :cleanup_orphaned do
      change Huddlz.Audit.MarkAutomatic
      description "Delete orphaned pending image and its storage files"
      require_atomic? false
      change Huddlz.Storage.Changes.DeleteStoredFiles
    end

    destroy :hard_delete do
      change {Huddlz.Audit.MarkAutomatic, only_oban?: true}
      description "Hard-delete a cover image and remove from storage"
      require_atomic? false
      change Huddlz.Storage.Changes.DeleteStoredFiles
    end
  end

  policies do
    # Background maintenance retains its existing policies. A signed-in
    # actor must prove address ownership before mutating community data.
    policy [action_type([:create, :update, :destroy]), actor_present()] do
      authorize_if Huddlz.Accounts.Checks.ConfirmedActor
    end

    # Only Oban workers, which have no actor, run these.
    policy action([:cleanup_orphaned, :orphaned_pending, :hard_delete]) do
      description "Cleanup is called by background jobs"
      authorize_if always()
    end
  end

  attributes do
    attribute :uploaded_by_id, :uuid

    attribute :deleted_at, :utc_datetime_usec do
      allow_nil? true
      public? false
      description "Timestamp when the image was soft-deleted"
    end
  end
end
