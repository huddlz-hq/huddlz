defmodule Huddlz.Communities.HuddlMessageReport do
  @moduledoc """
  Someone asking a group's organizers to look at a message in a huddl's chat.

  The message is hidden from whoever reported it, and the organizers decide whether
  to remove it. They aren't told who reported it. An organizer's own messages are
  reported to huddlz staff instead, as an `Huddlz.Accounts.AccountReport`.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Communities,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    fragments: [Huddlz.Accounts.ConfirmedWrites]

  alias Huddlz.Communities.HuddlMessageReport.Changes.TellOrganizers
  alias Huddlz.Communities.HuddlMessageReport.Checks.ForOrganizers

  postgres do
    table "huddl_message_reports"
    repo Huddlz.Repo

    references do
      reference :message, on_delete: :delete
      reference :reporter, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    create :report do
      description "Ask the group's organizers to look at a message"
      primary? true
      accept [:message_id]

      # The policy refuses callers who aren't signed in.
      change relate_actor(:reporter, allow_nil?: true)
      change TellOrganizers
    end
  end

  policies do
    policy action(:report) do
      description "Anyone who can read the message, unless they or an organizer wrote it"
      forbid_if Huddlz.Accounts.Checks.ImpersonatedActor
      authorize_if ForOrganizers
    end

    policy action_type(:read) do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id
    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :message, Huddlz.Communities.HuddlMessage do
      allow_nil? false
    end

    belongs_to :reporter, Huddlz.Accounts.User do
      allow_nil? false
    end
  end

  identities do
    identity :once_each, [:message_id, :reporter_id]
  end
end
