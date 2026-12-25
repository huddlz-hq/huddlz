defmodule Huddlz.Audit.Trail do
  @moduledoc """
  The PaperTrail settings every audited resource shares. A resource adds this
  fragment and names only what its own history leaves out.
  """
  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [AshPaperTrail.Resource]

  paper_trail do
    change_tracking_mode :snapshot
    store_action_name? true
    reference_source? false
    sensitive_attributes :ignore
    belongs_to_actor :actor, Huddlz.Accounts.User, domain: Huddlz.Accounts, on_delete: :nilify
    metadata :impersonation_id, :uuid
    metadata :impersonator_id, :uuid
    metadata :automatic?, :boolean
    version_extensions authorizers: [Ash.Policy.Authorizer]
    mixin {Huddlz.Audit.Version, :mixin, []}
  end
end
