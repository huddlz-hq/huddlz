defmodule Huddlz.Communities.HuddlMessageReport do
  @moduledoc """
  Someone saying what's wrong with a message in a huddl's chat.

  The message is hidden from whoever reported it, and the group's organizers decide
  whether to remove it. They're told what's wrong, but not who reported it. Threats
  and scams go to huddlz staff too, as an `Huddlz.Accounts.AccountReport` of the
  writer. Reports of an organizer's own messages go only to staff.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Communities,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    fragments: [Huddlz.Accounts.ConfirmedWrites]

  alias Huddlz.Accounts.AccountReport.Reason
  alias Huddlz.Communities.HuddlMessageReport.Changes.TellWhoDecides
  alias Huddlz.Communities.HuddlMessageReport.Checks.SomeoneElsesMessage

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
      description "Say what's wrong with a message, for whoever decides about it"
      primary? true
      accept [:message_id, :reason]
      allow_nil_input [:reason]

      validate present(:reason), message: "Say what's wrong."

      # The policy refuses callers who aren't signed in.
      change relate_actor(:reporter, allow_nil?: true)
      change TellWhoDecides
    end
  end

  policies do
    policy action(:report) do
      description "Anyone who can read the message, unless they wrote it"
      forbid_if Huddlz.Accounts.Checks.ImpersonatedActor
      authorize_if SomeoneElsesMessage
    end

    policy action_type(:read) do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :reason, Reason do
      description "What's wrong with the message"
      allow_nil? false
      public? true
    end

    attribute :staff_only, :boolean do
      description "Whether an organizer had written the message, so the organizers never hear of it"
      allow_nil? false
      default false
    end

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
