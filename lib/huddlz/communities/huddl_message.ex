defmodule Huddlz.Communities.HuddlMessage do
  @moduledoc """
  A message in a huddl's chat.

  Each huddl has one chat, on its page. Anyone signed in who can open the huddl reads
  and writes there, whether they're going or not. A writer can remove their own
  messages and the group's organizers can remove any. A writer's messages are hidden
  while their account is suspended, or their chat is paused.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Communities,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshRateLimiter],
    fragments: [Huddlz.Audit.Trail, Huddlz.Accounts.ConfirmedWrites]

  alias Huddlz.Accounts.AccountReport.Reason
  alias Huddlz.Communities.Changes.{Reauthorize, RequireActiveGroup}
  alias Huddlz.Communities.HuddlMessage.Changes.NotifyChat
  alias Huddlz.Communities.HuddlMessage.Checks.ChatOpenToActor
  alias Huddlz.Communities.Validations.HuddlTakesMessages
  alias Huddlz.RateLimit.Keys

  postgres do
    table "huddl_messages"
    repo Huddlz.Repo

    references do
      reference :huddl, on_delete: :delete
      reference :author, on_delete: :delete
    end

    custom_indexes do
      index [:huddl_id, :sent_at]
    end
  end

  # Removing a message removes its words. The history keeps who sent and removed it.
  paper_trail do
    ignore_attributes [:body]
  end

  # Reading words costs money. Organizer updates count towards the same limit.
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
      description "The messages in a huddl's chat, newest first"

      argument :huddl_id, :uuid do
        allow_nil? false
      end

      filter expr(huddl_id == ^arg(:huddl_id))
      prepare build(sort: [sent_at: :desc, id: :desc])
    end

    create :send do
      description "Write in a huddl's chat. The words are checked against the Code of Conduct first."
      primary? true
      accept [:huddl_id, :body]

      validate HuddlTakesMessages

      # The policy refuses callers who aren't signed in.
      change relate_actor(:author, allow_nil?: true)

      change RequireActiveGroup

      change {Huddlz.RulesCheck.CheckWords,
              attribute: :body, place: :chat, source: {:huddl, :huddl_id}}

      # Reading takes seconds, and the huddl can close to the writer meanwhile.
      change Reauthorize
      change NotifyChat
    end

    destroy :remove do
      description "Take a message out of the chat"
      require_atomic? false

      change RequireActiveGroup
    end

    destroy :destroy do
      description "System-only: remove someone's messages when their account is deleted."
      primary? true
    end
  end

  policies do
    policy action(:destroy) do
      forbid_if always()
    end

    policy action(:send) do
      description "Anyone signed in who can open the huddl, in their own name"
      forbid_if Huddlz.Accounts.Checks.ImpersonatedActor
      forbid_if Huddlz.Accounts.Checks.ChatPaused
      authorize_if ChatOpenToActor
    end

    policy action_type(:read) do
      description "Anyone signed in who can open the huddl, unless the message is hidden"
      authorize_if expr(huddl.chat_visible and not hidden)
    end

    policy action(:remove) do
      description "Its writer, and the group's owner and organizers"
      authorize_if expr(author_id == ^actor(:id))
      authorize_if expr(huddl.viewer_organizes_group)
    end
  end

  pub_sub do
    module Phoenix.PubSub
    name Huddlz.PubSub
    prefix "huddl"
    transform fn notification -> {:chat_changed, notification.data.huddl_id} end
    publish :send, [:huddl_id]
    publish :remove, [:huddl_id]
    publish :destroy, [:huddl_id]
  end

  attributes do
    uuid_primary_key :id

    attribute :body, :string do
      description "What the person wrote"
      allow_nil? false
      public? true
      constraints max_length: 1000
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

    has_many :reports, Huddlz.Communities.HuddlMessageReport do
      destination_attribute :message_id
    end
  end

  calculations do
    calculate :hidden, :boolean do
      description "Whether nobody sees it for now, because of who wrote it"
      calculation expr(not is_nil(author.suspended_at) or author.chat_paused)
    end

    calculate :by_organizer, :boolean do
      description "Whether its writer owns or organizes the group"

      calculation expr(
                    exists(
                      huddl.group.group_members,
                      user_id == parent(author_id) and role in [:owner, :organizer]
                    )
                  )
    end

    calculate :reported_as, {:array, Reason} do
      description "What people reported it as. Only the group's organizers are told, and not about their own."

      calculation expr(
                    if huddl.viewer_organizes_group and not by_organizer,
                      do: report_reasons,
                      else: []
                  )
    end

    calculate :reported_by_me, :boolean do
      description "Whether the viewer reported it, which hides it from them"
      calculation expr(exists(reports, reporter_id == ^actor(:id)))
    end
  end

  aggregates do
    list :report_reasons, :reports, :reason do
      uniq? true
      authorize? false
      filter expr(not staff_only)
    end
  end

  @doc "The words as they go into a report to huddlz staff, cut to what its details hold."
  def quote_for_staff(message),
    do: String.slice("They wrote in the chat: #{message.body}", 0, 1000)
end
