defmodule Huddlz.Communities.Group do
  @moduledoc """
  A group is a community container that can organize huddlz and manage members.
  """

  @name_length 3..100

  # A slug is the address of a group's pages and travels in every link
  # huddlz sends. 255 characters is two and a half times the longest name,
  # so a name keeps its whole slug unless transliteration stretches it a
  # long way (see `Group.Changes.GenerateSlug`).
  @slug_format ~r/\A[a-z0-9-]+\z/
  @slug_max_length 255

  require Ash.Query
  alias Huddlz.Communities.Group.Validations.NoUpcomingHuddlz
  alias Huddlz.Communities.ReleaseSpots
  alias Huddlz.NameRules

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Communities,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    # In this order: a permanent deletion tells each member's open pages to
    # visit themselves again before it tells the pages that follow the group
    # that the group changed. A page that hears the second first acts on a
    # group that is gone, and says so in its own words instead of a visit's.
    notifiers: [Huddlz.Communities.MembershipEvents, Ash.Notifier.PubSub],
    extensions: [
      AshJsonApi.Resource,
      AshGraphql.Resource,
      AshArchival.Resource
    ],
    fragments: [Huddlz.Audit.Trail, Huddlz.Accounts.ConfirmedWrites]

  graphql do
    type :group

    queries do
      read_one :get_group, :get_by_slug
      list :list_groups, :read
      list :search_groups, :search
      # `viewerGroups` mirrors the `Communities.groups_for_actor/1` Elixir interface and
      # the `/groups` LiveView: returns groups the actor owns or has joined.
      # Pass `relationship: hosting | joined | all` to scope the result.
      list :viewer_groups, :groups_for_actor
      list :archived_groups, :archived
      read_one :get_group_history, :get_visible_by_slug
      action :group_overview, :overview
    end

    mutations do
      create :create_group, :create_group
      update :update_group, :update_details
      destroy :delete_group, :destroy
      destroy :archive_group, :archive
      update :restore_group, :unarchive, read_action: :read_with_archived
    end
  end

  json_api do
    type "group"

    default_fields [
      :id,
      :name,
      :slug,
      :description,
      :location,
      :time_zone,
      :is_public,
      :latitude,
      :longitude,
      :archived_at,
      :image_url
    ]

    routes do
      base "/groups"

      get :read
      index :read
      index :search, route: "/search"
      index :groups_for_actor, route: "/mine"
      get :get_by_slug, route: "/by_slug/:slug"
      post :create_group
      patch :update_details
      delete :destroy
      delete :archive, route: "/:id/archive"
      patch :unarchive, route: "/:id/restore", read_action: :read_with_archived
      index :archived, route: "/archived"
      get :get_visible_by_slug, route: "/history/:slug"
    end
  end

  postgres do
    table "groups"
    repo Huddlz.Repo

    custom_indexes do
      index [:owner_id]

      index "ST_MakePoint(longitude, latitude)",
        name: "groups_location_gist_index",
        using: "GIST",
        where: "latitude IS NOT NULL AND longitude IS NOT NULL"
    end
  end

  paper_trail do
    ignore_attributes [:inserted_at, :updated_at]
  end

  archive do
    exclude_destroy_actions([:destroy])

    exclude_read_actions([
      :read_with_archived,
      :get_visible_by_slug,
      :archived,
      :get_for_organize
    ])
  end

  actions do
    action :drop_in?, :boolean do
      description "Whether the actor is a drop-in with an open reminder at this group."

      argument :group_id, :uuid, allow_nil?: false

      run fn input, context ->
        __MODULE__
        |> Ash.Query.for_read(:groups_for_actor, %{relationship: :dropped_in},
          actor: context.actor
        )
        |> Ash.Query.filter(id == ^input.arguments.group_id)
        |> Ash.exists()
      end
    end

    action :drop_ins, :map do
      description "Dropped-in groups with one RSVP fact each, newest activity first."

      argument :limit, :integer do
        constraints min: 1
      end

      run Huddlz.Communities.Group.Actions.DropIns
    end

    action :overview, :map do
      description """
      Organizer overview figures for a group over a period: members and
      this month's joins, RSVPs in the period against the period before,
      and people waitlisted now, each with sparkline points. Periods are
      "30d", "90d" (default) and "12m".
      """

      argument :group_id, :uuid, allow_nil?: false

      argument :period, :string do
        default "90d"
      end

      run Huddlz.Communities.Group.Actions.Overview
    end

    defaults [:create, :read]

    destroy :destroy do
      primary? true
      require_atomic? false
      change Huddlz.Communities.Group.Changes.HoldInOrder
      change {Huddlz.Accounts.AccountLifecycleLock, participants: [:actor]}
      validate {NoUpcomingHuddlz, before: "deleting"}, before_action?: true
      change Huddlz.Communities.Group.Changes.NotifyArchived
    end

    destroy :archive do
      require_atomic? false
      change Huddlz.Communities.Group.Changes.LockLifecycle
      change {Huddlz.Accounts.AccountLifecycleLock, participants: [:actor]}
      validate {NoUpcomingHuddlz, before: "archiving"}, before_action?: true
      change Huddlz.Communities.Group.Changes.NotifyArchived
    end

    update :unarchive do
      require_atomic? false
      accept []
      atomic_upgrade_with :read_with_archived
      change Huddlz.Communities.Group.Changes.LockLifecycle
      change set_attribute(:archived_at, nil)
    end

    read :read_with_archived do
      description "Authorized access to active groups and retained member history."
    end

    read :get_visible_by_slug do
      argument :slug, :string, allow_nil?: false
      get? true
      filter expr(slug == ^arg(:slug))
    end

    read :archived do
      filter expr(not is_nil(archived_at))
      filter expr(owner_id == ^actor(:id) or exists(group_members, user_id == ^actor(:id)))
      pagination offset?: true, countable: true, required?: false, default_limit: 20
      prepare build(sort: [name: :asc])
    end

    create :create_group do
      change {Huddlz.Accounts.AccountLifecycleLock, participants: [:actor]}
      description "Create a new group; the owner is always the current actor."
      accept [:name, :description, :location, :latitude, :longitude, :time_zone, :is_public]

      validate present(:description), message: "is required"

      # Not trimmed: a slug is judged exactly as it was given.
      argument :slug, :string, allow_nil?: true, constraints: [trim?: false]
      argument :provided_latitude, :float, allow_nil?: true, public?: false
      argument :provided_longitude, :float, allow_nil?: true, public?: false

      argument :pending_image_id, :uuid, public?: false
      change Huddlz.Communities.Changes.ReplaceCover

      change Huddlz.Communities.Group.Changes.SetOwnerToActor
      change Huddlz.Communities.Group.Changes.AddOwnerAsMember
      change Huddlz.Communities.Group.Changes.GenerateSlug
      change Huddlz.Geocoding.ApplyProvidedCoordinates
      change {Huddlz.Geocoding.GeocodeChange, field: :location}
    end

    read :search do
      description "Discover groups by name or description and distance from their home location. Without text search, sorts by name."

      argument :search, :string

      argument :search_latitude, :float, allow_nil?: true, constraints: [min: -90, max: 90]
      argument :search_longitude, :float, allow_nil?: true, constraints: [min: -180, max: 180]

      argument :distance_miles, :integer do
        default 25
        constraints min: 5, max: 100
      end

      pagination offset?: true, countable: true, required?: false, default_limit: 20

      prepare Huddlz.Communities.Group.Preparations.ApplyTrigramSearch
      prepare Huddlz.Communities.Group.Preparations.FilterByDistance
    end

    read :worth_watching do
      description "Public groups near a place that the actor has not joined, the ones meeting soonest first."

      argument :search_latitude, :float, allow_nil?: false, constraints: [min: -90, max: 90]
      argument :search_longitude, :float, allow_nil?: false, constraints: [min: -180, max: 180]
      argument :distance_miles, :integer, default: 25, constraints: [min: 5, max: 100]

      filter expr(is_public and not exists(group_members, user_id == ^actor(:id)))

      prepare Huddlz.Communities.Group.Preparations.FilterByDistance
      prepare build(sort: [next_starts_at: :asc_nils_last, name: :asc], limit: 6)
    end

    read :get_by_owner do
      description "Get groups owned by the current actor. Optional `:search` arg applies trigram search."

      argument :search, :string

      pagination offset?: true, countable: true, required?: false, default_limit: 20

      filter expr(owner_id == ^actor(:id))
      prepare Huddlz.Communities.Group.Preparations.ApplyTrigramSearch
    end

    read :get_organizable do
      description """
      Groups the actor actually organizes — they own the group, or are an
      `:organizer` GroupMember of it. Sorted alphabetically by name.

      Administrators are not auto-included: the workspace is management,
      so the sidebar and picker stay scoped to groups the actor truly
      organizes.
      """

      pagination offset?: true, countable: true, required?: false, default_limit: 50

      filter expr(
               owner_id == ^actor(:id) or
                 exists(group_members, user_id == ^actor(:id) and role == :organizer)
             )
    end

    read :get_joined do
      description "Get groups the current actor has joined but does not own. Optional `:search` arg applies trigram search."

      argument :search, :string

      pagination offset?: true, countable: true, required?: false, default_limit: 20

      filter expr(
               exists(group_members, user_id == ^actor(:id)) and
                 owner_id != ^actor(:id)
             )

      prepare Huddlz.Communities.Group.Preparations.ApplyTrigramSearch
    end

    read :groups_for_actor do
      description """
      Groups the actor either owns or has joined. The `:relationship` arg
      scopes the result: `:hosting` (owned), `:joined` (member but not
      owner), or `:all` (default — both). Sorted alphabetically by name.

      `:dropped_in` is the odd one out: public groups the actor has *not*
      joined but holds an RSVP or waitlist spot with, or held an RSVP at a
      completed huddl of. Groups they said "Not now" to, left, or were
      removed from are left out. It is never part of `:all`.
      """

      argument :relationship, :atom do
        default :all
        constraints one_of: [:all, :hosting, :joined, :dropped_in]
      end

      pagination offset?: true, countable: true, required?: false, default_limit: 20

      prepare Huddlz.Communities.Group.Preparations.ApplyGroupRelationshipFilter
      prepare Huddlz.Communities.Group.Preparations.ApplyTrigramSearch
    end

    read :get_by_slug do
      description "Get a group by its slug"

      argument :slug, :string, allow_nil?: false

      get? true
      filter expr(slug == ^arg(:slug))
    end

    read :get_for_organize do
      description """
      Read a group the actor owns or helps organize, including archived
      groups. Both opening a workspace by slug and refreshing it by id
      use this action's organizer policies.
      """
    end

    update :update_details do
      description "Update group details"
      change Huddlz.Communities.Changes.RequireActiveGroup

      # Both locks prepend their hooks. Take the actor's lifecycle lock first.
      change {Huddlz.Accounts.AccountLifecycleLock, participants: [:actor]} do
        where [changing(:is_public), attribute_equals(:is_public, false)]
      end

      change before_action(&ReleaseSpots.when_group_becomes_private/2) do
        where [changing(:is_public), attribute_equals(:is_public, false)]
      end

      accept [
        :name,
        :description,
        :location,
        :latitude,
        :longitude,
        :time_zone,
        :is_public,
        :slug
      ]

      require_atomic? false

      argument :pending_image_id, :uuid, public?: false
      change Huddlz.Communities.Changes.ReplaceCover

      argument :provided_latitude, :float, allow_nil?: true, public?: false
      argument :provided_longitude, :float, allow_nil?: true, public?: false

      validate present(:description),
        where: [changing(:description, touching?: true)],
        message: "is required"

      change Huddlz.Geocoding.ApplyProvidedCoordinates
      change {Huddlz.Geocoding.GeocodeChange, field: :location}
    end

    update :transfer_ownership do
      change {Huddlz.Accounts.AccountLifecycleLock,
              participants: [:actor, :owner_id, :new_owner_id]}

      description "Transfer the group ownership to another user; demotes the previous owner to organizer."

      accept []
      require_atomic? false

      argument :new_owner_id, :uuid, allow_nil?: false

      validate Huddlz.Communities.Group.Validations.NewOwnerIsExistingMember

      change Huddlz.Communities.Group.Changes.TransferOwnership
    end
  end

  policies do
    policy action([:drop_ins, :drop_in?]) do
      authorize_if actor_present()
    end

    # Anyone with a confirmed address can create a group, administrators included.
    policy action(:create_group) do
      authorize_if actor_present()
    end

    # Decided from the record in hand, before the owner is looked up.
    policy action([:update_details, :transfer_ownership]) do
      authorize_if expr(owner_id == ^actor(:id))
    end

    # Whatever is done to a group after it is created is its owner's to do.
    policy action_type([:update, :destroy]) do
      authorize_if relates_to_actor_via(:owner)
    end

    # Overview figures are organizer planning data.
    policy action([:overview, :get_for_organize]) do
      authorize_if Huddlz.Accounts.Checks.ConfirmedActor
    end

    policy action(:overview) do
      description "Owner or :organizer member can read the group's overview figures"
      authorize_if Huddlz.Communities.Group.Checks.OrganizesGroupArgument
    end

    # Owner or :organizer member can open the per-group organizer workspace.
    policy action(:get_for_organize) do
      description "Owner or :organizer member can manage this group as an organizer"
      authorize_if expr(owner_id == ^actor(:id))
      authorize_if expr(exists(group_members, user_id == ^actor(:id) and role == :organizer))
    end

    # Anyone can read public groups, owner and members can read private groups
    policy action_type(:read) do
      description "Allow reading public groups or groups the actor is related to"
      authorize_if expr(is_public == true and is_nil(archived_at))
      authorize_if relates_to_actor_via(:members)
    end
  end

  pub_sub do
    module Phoenix.PubSub
    name Huddlz.PubSub
    prefix "group"
    transform fn notification -> {:group_changed, notification.data.id} end

    publish :archive, [:id]
    publish :unarchive, [:id]
    publish :update_details, [:id]
    publish :destroy, [:id]
  end

  validations do
    validate string_length(:name, min: @name_length.first, max: @name_length.last) do
      message "Must be between 3 and 100 characters"
    end

    validate {NameRules, attribute: :name, refuse: [:links, :staff]} do
      where changing(:name)
    end

    validate match(:slug, @slug_format) do
      where changing(:slug, touching?: true)
      message "Use only lowercase letters, numbers, and hyphens"
    end

    validate string_length(:slug, max: @slug_max_length) do
      where changing(:slug, touching?: true)
      message "Must be at most #{@slug_max_length} characters"
    end

    # /groups/new is the page that creates a group.
    validate attribute_does_not_equal(:slug, "new") do
      where changing(:slug, touching?: true)
      message "That address is taken by huddlz"
    end

    validate Huddlz.TimeZone.Validation do
      where action_is([:create_group, :update_details])
    end
  end

  def active?(%{archived_at: nil}), do: true
  def active?(_group), do: false

  # Counts code points, as the name's length validation does.
  @doc false
  def valid_name_length?(name) do
    length(String.codepoints(to_string(name))) in @name_length
  end

  @doc false
  def slug_max_length, do: @slug_max_length

  attributes do
    attribute :archived_at, :utc_datetime_usec, public?: true

    uuid_primary_key :id

    attribute :name, :ci_string do
      allow_nil? false
      public? true
    end

    attribute :description, :ci_string do
      public? true
      constraints max_length: 5000
    end

    attribute :location, :string do
      allow_nil? false
      public? true
      constraints min_length: 1, max_length: 500
    end

    attribute :time_zone, :string do
      allow_nil? false
      public? true
      constraints min_length: 1, max_length: 100
    end

    attribute :is_public, :boolean do
      allow_nil? false
      public? true
      default true
    end

    attribute :slug, :string do
      allow_nil? false
      public? true
      # Not trimmed: a slug is judged exactly as it was given.
      constraints trim?: false
    end

    attribute :latitude, :float do
      allow_nil? false
      public? true
      description "Geocoded latitude of group location"
      constraints min: -90, max: 90
    end

    attribute :longitude, :float do
      allow_nil? false
      public? true
      description "Geocoded longitude of group location"
      constraints min: -180, max: 180
    end

    create_timestamp :created_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :owner, Huddlz.Accounts.User do
      read_action :read_for_others
      allow_nil? false
    end

    has_many :group_members, Huddlz.Communities.GroupMember

    has_many :drop_in_reminders, Huddlz.Communities.DropInReminder

    has_many :group_invitations, Huddlz.Communities.GroupInvitation

    many_to_many :members, Huddlz.Accounts.User do
      read_action :read_for_others
      through Huddlz.Communities.GroupMember
      source_attribute_on_join_resource :group_id
      destination_attribute_on_join_resource :user_id
    end

    has_many :huddlz, Huddlz.Communities.Huddl

    has_many :recent_huddlz, Huddlz.Communities.Huddl do
      description "Huddlz of the last 12 weeks, newest first, without those of organizers the actor blocked."
      read_action :past

      filter expr(
               starts_at > ago(12, :week) and
                 not exists(organizer_blocks, blocker_id == ^actor(:id))
             )
    end

    has_many :coming_huddlz, Huddlz.Communities.Huddl do
      description "Huddlz happening now or in the next 4 weeks, soonest first."
      read_action :upcoming
      filter expr(starts_at < from_now(4, :week))
      sort starts_at: :asc
    end

    has_one :next_huddl, Huddlz.Communities.Huddl do
      description "The huddl happening now, or the soonest one to come."
      from_many? true
      read_action :upcoming
      sort starts_at: :asc
    end

    has_many :group_images, Huddlz.Communities.GroupImage

    has_many :group_locations, Huddlz.Communities.GroupLocation
  end

  calculations do
    calculate :owned_by_me, :boolean do
      public? true
      description "Whether the current caller owns this group"
      calculation expr(not is_nil(^actor(:id)) and owner_id == ^actor(:id))
    end

    calculate :image_url, :string do
      public? true
      sortable? false
      filterable? false
      description "Absolute URL for the group's current image; null without one"
      calculation Huddlz.Communities.Group.Calculations.ImageUrl
    end

    calculate :search_relevance, :float do
      argument :query, :string, allow_nil?: false

      calculation expr(
                    # Weight name matches higher (0.7) than description matches (0.3)
                    trigram_similarity(name, ^arg(:query)) * 0.7 +
                      trigram_similarity(description, ^arg(:query)) * 0.3
                  )
    end
  end

  aggregates do
    first :viewer_role, :group_members, :role do
      description "The current actor's persisted membership role in this group"
      filter expr(user_id == ^actor(:id))
    end

    first :current_image_url, :group_images, :thumbnail_path do
      description "Returns the thumbnail path of the group's current image"
      sort inserted_at: :desc
      filter expr(is_nil(deleted_at))
    end

    min :next_starts_at, :huddlz, :starts_at do
      description "When the huddl happening now, or the soonest one to come, starts."
      read_action :upcoming
    end

    count :member_count, :group_members do
      description "Members in the group, including owner and organizers; suspended accounts are not counted"
      authorize? false
      filter expr(is_nil(user.suspended_at))
    end
  end

  identities do
    identity :unique_name, [:name]
    identity :unique_slug, [:slug]
  end
end
