defmodule Huddlz.Accounts.ConfirmedWrites do
  @moduledoc """
  The rule every resource people take part through shares: a signed-in actor
  must have proved they own their address before writing. A write without an
  actor is background maintenance and is left to the resource's own policies.
  """
  use Spark.Dsl.Fragment, of: Ash.Resource, authorizers: [Ash.Policy.Authorizer]

  policies do
    policy [action_type([:create, :update, :destroy]), actor_present()] do
      authorize_if Huddlz.Accounts.Checks.ConfirmedActor
    end
  end
end
