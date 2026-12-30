defmodule Huddlz.Communities.HuddlUpdate do
  @moduledoc """
  Something a huddl's organizers want the people going to know.

  It reaches everyone with an RSVP as it's sent, and stays on the huddl's page for
  them and for anyone who RSVPs later. Everyone else sees how many there are.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Communities,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshJsonApi.Resource, AshGraphql.Resource, AshRateLimiter],
    fragments: [Huddlz.Audit.Trail, Huddlz.Accounts.ConfirmedWrites]

  alias Huddlz.Communities.Changes.{Reauthorize, RequireActiveGroup}
  alias Huddlz.Communities.HuddlUpdate.Changes.NotifyPeopleGoing
  alias Huddlz.Communities.HuddlUpdate.Validations.HuddlTakesUpdates
  alias Huddlz.RateLimit.Keys

  graphql do
    type :huddl_update

    queries do
      list :huddl_updates, :for_huddl
    end

    mutations do
      create :send_huddl_update, :send
      destroy :remove_huddl_update, :remove
    end
  end

  json_api do
    type "huddl_update"

    default_fields [:id, :huddl_id, :body, :author_name, :sent_at]

    routes do
      base "/huddl_updates"

      index :for_huddl, route: "/by_huddl"
      post :send
      delete :remove
    end
  end

  postgres do
    table "huddl_updates"
    repo Huddlz.Repo

    references do
      reference :huddl, on_delete: :delete
      reference :author, on_delete: :delete
    end

    custom_indexes do
      index [:huddl_id, :sent_at]
    end
  end

  # Removing an update removes its words. The history keeps who sent and removed it.
  paper_trail do
    ignore_attributes [:body]
  end

  # Reading words costs money.
  rate_limit do
    backend Huddlz.RateLimit

    action :send,
      limit: 30,
      per: :timer.hours(1),
      key: &Keys.rules_check/2,
      on: :before_transaction
  end

  actions do
    defaults [:read]

    read :for_huddl do
      description "A huddl's updates, newest first"

      argument :huddl_id, :uuid do
        allow_nil? false
      end

      filter expr(huddl_id == ^arg(:huddl_id))
      prepare build(sort: [sent_at: :desc, id: :desc])
    end

    create :send do
      description """
      Send an update to everyone going to a huddl. The words are checked against the
      Code of Conduct first. When nothing is sent, the error's code says why.
      confirmation_required: they could be read badly, so change them, or say that they
      should go as they are and send them again. breaks_rules: change them.
      held_for_staff: they read as a threat or a risk to a child, and huddlz staff will
      look at them.
      """

      primary? true
      accept [:huddl_id, :body]

      argument :send_as_is, :boolean do
        description "The writer has seen that the words could be read badly, and wants them sent"
        default false
      end

      validate HuddlTakesUpdates

      # The policy refuses callers who aren't signed in.
      change relate_actor(:author, allow_nil?: true)

      change RequireActiveGroup

      change {Huddlz.RulesCheck.CheckWords,
              attribute: :body, place: :update, source: {:huddl, :huddl_id}}

      # Reading takes seconds, and the writer can stop being an organizer meanwhile.
      change Reauthorize
      change NotifyPeopleGoing
    end

    destroy :remove do
      description "Take an update off the huddl's page. Emails that have gone out can't be taken back."
      primary? true
      require_atomic? false

      change RequireActiveGroup
    end
  end

  policies do
    policy action(:send) do
      description "The group's owner and organizers write updates, in their own name"
      forbid_if Huddlz.Accounts.Checks.ImpersonatedActor

      authorize_if {Huddlz.Communities.Checks.HoldsGroupRole, role: :organizer, via: :huddl_id}
    end

    policy action_type(:read) do
      description "People going, and the group's owner and organizers"
      authorize_if expr(huddl.updates_visible)
    end

    policy action(:remove) do
      authorize_if expr(huddl.viewer_organizes_group)
    end
  end

  pub_sub do
    module Phoenix.PubSub
    name Huddlz.PubSub
    prefix "huddl"
    transform fn notification -> {:huddl_changed, notification.data.huddl_id} end
    publish :send, [:huddl_id]
    publish :remove, [:huddl_id]
  end

  attributes do
    uuid_primary_key :id

    attribute :body, :string do
      description "What the organizer wrote"
      allow_nil? false
      public? true
      constraints max_length: 2000
    end

    create_timestamp :sent_at do
      public? true
    end
  end

  relationships do
    belongs_to :huddl, Huddlz.Communities.Huddl do
      allow_nil? false
      attribute_public? true
    end

    belongs_to :author, Huddlz.Accounts.User do
      read_action :read_for_others
      allow_nil? false
    end
  end

  calculations do
    calculate :author_name,
              :string,
              expr(
                if is_nil(author.suspended_at),
                  do: author.display_name,
                  else: "Suspended account"
              ) do
      public? true
      description "The organizer who wrote it, or a neutral label once their account is suspended"
    end
  end
end
