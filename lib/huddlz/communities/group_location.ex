defmodule Huddlz.Communities.GroupLocation do
  @moduledoc """
  An address book location: a place (Google place id and coordinates), the
  organizer's own address text for it, and an optional friendly name. Nothing
  about an entry has to be unique; organizers tidy their own address book.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Communities,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshJsonApi.Resource, AshGraphql.Resource],
    fragments: [Huddlz.Audit.Trail, Huddlz.Accounts.ConfirmedWrites]

  graphql do
    type :group_location

    queries do
      list :group_locations, :by_group
    end

    mutations do
      create :create_group_location, :create
      update :update_group_location, :update
      destroy :delete_group_location, :destroy
    end
  end

  json_api do
    type "group_location"

    routes do
      base "/group_locations"

      index :by_group, route: "/by_group"
      post :create
      patch :update
      delete :destroy
    end
  end

  paper_trail do
    ignore_attributes [:inserted_at, :updated_at]
  end

  postgres do
    table "group_locations"
    repo Huddlz.Repo

    references do
      reference :group, on_delete: :delete
    end
  end

  actions do
    defaults [:read]

    destroy :destroy do
      primary? true
      require_atomic? false
      change Huddlz.Communities.GroupLocation.Changes.PreventScheduledDeletion
    end

    create :create do
      primary? true
      accept [:name, :address, :place_id, :latitude, :longitude, :time_zone, :group_id]
    end

    update :update do
      primary? true
      accept [:name, :address]
      require_atomic? false

      validate present(:name) do
        where changing(:name)
        message "Name is required"
      end
    end

    read :by_group do
      argument :group_id, :uuid, allow_nil?: false
      filter expr(group_id == ^arg(:group_id))
      prepare build(sort: [name: :asc])
    end
  end

  policies do
    policy action(:create) do
      authorize_if {Huddlz.Communities.Checks.HoldsGroupRole, role: :organizer, via: :group_id}
    end

    # The address book belongs to the people who run the group. An entry may
    # be used only by a members-only huddl or a draft, or not at all, so
    # everyone else learns a place from a huddl they can see, never from here.
    policy action_type([:read, :update, :destroy]) do
      authorize_if Huddlz.Communities.Checks.OrganizesGroup
    end
  end

  pub_sub do
    module Phoenix.PubSub
    name Huddlz.PubSub
    prefix "group_location"
    transform fn notification -> {:locations_changed, notification.data.group_id} end

    publish_all :create, ["group", :group_id]
    publish_all :update, ["group", :group_id]
    publish_all :destroy, ["group", :group_id]
  end

  changes do
    change Huddlz.Communities.Changes.RequireActiveGroup, on: [:create, :update, :destroy]
    change Huddlz.Communities.GroupLocation.Changes.NormalizeAddress, on: [:create, :update]
  end

  validations do
    validate Huddlz.TimeZone.Validation do
      where action_is(:create)
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :name, :string do
      public? true
      description "Optional friendly name (e.g., 'Community Center')"
      constraints max_length: 200
    end

    attribute :address, :string do
      allow_nil? false
      public? true
      description "The organizer's address text, filled in from the place and freely editable"
      constraints min_length: 1, max_length: 500
    end

    attribute :place_id, :string do
      public? true

      description "Google place id, when known; lets map links open exactly this place"
      constraints max_length: 300
    end

    attribute :latitude, :float do
      allow_nil? false
      public? true
      constraints min: -90, max: 90
    end

    attribute :longitude, :float do
      allow_nil? false
      public? true
      constraints min: -180, max: 180
    end

    attribute :time_zone, :string do
      allow_nil? false
      public? true
      constraints min_length: 1, max_length: 100
    end

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :group, Huddlz.Communities.Group do
      read_action :read_with_archived
      allow_nil? false
    end

    has_many :huddlz, Huddlz.Communities.Huddl
  end
end
