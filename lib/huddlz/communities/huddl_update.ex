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
    extensions: [AshJsonApi.Resource, AshGraphql.Resource],
    fragments: [Huddlz.Audit.Trail, Huddlz.Accounts.ConfirmedWrites]

  alias Huddlz.Accounts.AccountLifecycleLock
  alias Huddlz.Communities.Changes.{Reauthorize, RequireActiveGroup}
  alias Huddlz.Communities.Huddl.Changes.RecipientHelpers
  alias Huddlz.Communities.HuddlUpdate.Changes.NotifyPeopleGoing
  alias Huddlz.Communities.HuddlUpdate.Validations.{HuddlTakesUpdates, NotSentBefore}
  alias Huddlz.Notifications

  require Ash.Query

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

      argument :submission, :uuid do
        description "The id the update gets, so that a page can't send it twice"
        public? false
      end

      validate HuddlTakesUpdates

      change set_attribute(:id, arg(:submission)), where: present(:submission)

      validate NotSentBefore do
        before_action? true
      end

      # The policy refuses callers who aren't signed in.
      change relate_actor(:author, allow_nil?: true)

      change RequireActiveGroup

      change {Huddlz.RulesCheck.CheckWords,
              attribute: :body, place: :update, source: {:huddl, :huddl_id}}

      change Reauthorize

      validate HuddlTakesUpdates do
        before_action? true
      end

      # Not before the words are read, which can take longer for one than for the next.
      change before_action(fn changeset, _context ->
               Ash.Changeset.force_change_attribute(changeset, :sent_at, DateTime.utc_now())
             end)

      change NotifyPeopleGoing
    end

    destroy :remove do
      description "Take an update off the huddl's page. Emails that have gone out can't be taken back."
      primary? true
      require_atomic? false

      change RequireActiveGroup
      # After the group's, so that it's in front: accounts are locked before groups.
      change {AccountLifecycleLock, participants: [:actor], refuse_suspended?: true}
      change Reauthorize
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

    attribute :check_said, :atom do
      description "What the rules check made of the words: fine, or could be read badly"
      constraints one_of: [:send, :ask]
    end

    attribute :check_rule, :string do
      description "The rule the check named, when the organizer sent the words anyway"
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

  @doc """
  Everyone an update from this person is for: whoever has an RSVP, but not the waitlist,
  since an update is for the people who will be there.
  """
  @spec going(Ecto.UUID.t(), Ecto.UUID.t()) :: [Ecto.UUID.t()]
  def going(huddl_id, author_id), do: RecipientHelpers.going_user_ids(huddl_id) -- [author_id]

  @doc "How many of them would get it, leaving out suspended and deleted accounts."
  @spec reach(Ecto.UUID.t(), Ecto.UUID.t()) :: non_neg_integer()
  def reach(huddl_id, author_id) do
    huddl_id
    |> going(author_id)
    |> Notifications.count_reachable(:organizer_update, %{"huddl_id" => huddl_id})
  end

  @doc "Whether an update with this id was ever sent. The history knows, once it's removed."
  @spec sent?(Ecto.UUID.t()) :: boolean()
  def sent?(id) do
    __MODULE__.Version
    |> Ash.Query.filter(version_source_id == ^id)
    |> Ash.exists?(authorize?: false)
  end
end
