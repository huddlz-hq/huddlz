defmodule Huddlz.Communities.GroupMember do
  @moduledoc """
  Represents membership of users in groups with different roles (owner, organizer, member).
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Communities,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Huddlz.Communities.MembershipEvents, Huddlz.Communities.ActivityLog],
    extensions: [AshPaperTrail.Resource, AshJsonApi.Resource, AshGraphql.Resource]

  graphql do
    type :group_member

    queries do
      list :group_members, :get_by_group
      list :viewer_memberships, :get_by_user
    end

    mutations do
      create :join_group, :join_group
      destroy :leave_group, :leave_group
      create :add_member, :add_member
      destroy :remove_member, :remove_member, read_action: :read_roster
      update :change_member_role, :change_role, read_action: :read_roster
    end
  end

  json_api do
    type "group_member"

    routes do
      base "/group_members"

      index :get_by_group, route: "/by_group"
      index :get_by_user, route: "/mine"
      post :join_group, route: "/join"
      delete :leave_group
      post :add_member, route: "/add"
      route :delete, "/remove", :remove_member_by_ids
      patch :change_role, route: "/role"
    end
  end

  paper_trail do
    change_tracking_mode :snapshot
    store_action_name? true
    reference_source? false
    sensitive_attributes :ignore
    ignore_attributes [:inserted_at, :updated_at]
    belongs_to_actor :actor, Huddlz.Accounts.User, domain: Huddlz.Accounts, on_delete: :nilify
    metadata :impersonation_id, :uuid
    metadata :impersonator_id, :uuid
    metadata :automatic?, :boolean
    version_extensions authorizers: [Ash.Policy.Authorizer]
    mixin {Huddlz.Audit.Version, :mixin, []}
  end

  alias Huddlz.Communities.GroupLock
  alias Huddlz.Communities.GroupMember.Checks.GroupOrganizer
  alias Huddlz.Communities.GroupMember.Checks.GroupOwner
  alias Huddlz.Communities.GroupMember.Checks.PublicGroup

  @owner_leave_message "owners cannot leave their own group; transfer ownership first"

  postgres do
    table "group_members"
    repo Huddlz.Repo

    references do
      reference :group, on_delete: :delete
    end

    custom_indexes do
      index [:user_id]
    end
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      primary? true
      change {Huddlz.Accounts.AccountLifecycleLock, participants: [:actor, :user_id]}
    end

    create :add_member do
      change Huddlz.Communities.Changes.RequireActiveGroup
      change {Huddlz.Accounts.AccountLifecycleLock, participants: [:actor, :user_id]}
      description "Add a user to a group"

      argument :group_id, :uuid do
        allow_nil? false
      end

      argument :user_id, :uuid do
        allow_nil? false
      end

      argument :role, :string do
        allow_nil? false
        default "member"
      end

      # The :owner role is never settable through this action — owners are
      # minted only by group creation and Group.:transfer_ownership (via the
      # internal :add_owner action). This mirrors :change_role, which also
      # refuses :owner.
      validate Huddlz.Communities.GroupMember.Validations.AssignableRole

      change manage_relationship(:group_id, :group, type: :append)
      change manage_relationship(:user_id, :user, type: :append)
      change set_attribute(:role, arg(:role))
      change Huddlz.Communities.GroupMember.Changes.NotifyAdded
    end

    create :add_owner do
      change {Huddlz.Accounts.AccountLifecycleLock, participants: [:actor, :user_id]}

      description """
      Internal helper used by group creation and Group.:transfer_ownership to
      add the owner as an :owner member. Always forbidden by policy — callers
      must pass `authorize?: false`. Owner promotion otherwise only happens via
      Group.:transfer_ownership.
      """

      argument :group_id, :uuid do
        allow_nil? false
      end

      argument :user_id, :uuid do
        allow_nil? false
      end

      change manage_relationship(:group_id, :group, type: :append)
      change manage_relationship(:user_id, :user, type: :append)
      change set_attribute(:role, :owner)
      change Huddlz.Communities.GroupMember.Changes.NotifyAdded
    end

    create :accept_invitation do
      change Huddlz.Communities.Changes.RequireActiveGroup
      change {Huddlz.Accounts.AccountLifecycleLock, participants: [:actor, :user_id]}

      description """
      Internal helper used only after a GroupInvitation acceptance has been
      authorized. It grants the invited role without sending the unrelated
      "added directly" notification.
      """

      argument :group_id, :uuid do
        allow_nil? false
      end

      argument :user_id, :uuid do
        allow_nil? false
      end

      argument :role, :atom do
        allow_nil? false
        constraints one_of: [:member, :organizer]
      end

      change manage_relationship(:group_id, :group, type: :append)
      change manage_relationship(:user_id, :user, type: :append)
      change set_attribute(:role, arg(:role))
    end

    destroy :remove_member do
      change Huddlz.Communities.Changes.RequireActiveGroup
      change Huddlz.Communities.GroupMember.Changes.DecideUnderGroupLock
      description "Remove a user from a group"
      require_atomic? false

      argument :group_id, :uuid do
        allow_nil? false
      end

      argument :user_id, :uuid do
        allow_nil? false
      end

      filter expr(group_id == ^arg(:group_id))
      filter expr(user_id == ^arg(:user_id))

      validate attribute_does_not_equal(:role, :owner) do
        message "the group owner cannot be removed; transfer ownership first"
      end

      change Huddlz.Communities.GroupMember.Changes.NotifyRemoved
      change Huddlz.Communities.GroupMember.Changes.CloseDropInReminder
      change Huddlz.Communities.GroupMember.Changes.ReleaseMembersOnlySpots
    end

    action :remove_member_by_ids, :struct do
      description "JSON:API entry point that mirrors :remove_member; takes group_id + user_id, finds the membership, destroys it via :remove_member."
      constraints instance_of: Huddlz.Communities.GroupMember

      argument :group_id, :uuid do
        allow_nil? false
      end

      argument :user_id, :uuid do
        allow_nil? false
      end

      run Huddlz.Communities.GroupMember.Actions.RemoveMemberByIds
    end

    update :change_role do
      change Huddlz.Communities.Changes.RequireActiveGroup
      change Huddlz.Communities.GroupMember.Changes.DecideUnderGroupLock

      description "Change a member's role within a group (owner only). Cannot promote to :owner — use Group.:transfer_ownership."

      accept [:role]
      require_atomic? false

      validate Huddlz.Communities.GroupMember.Validations.CurrentOwnerCannotChangeRole

      validate attribute_in(:role, [:member, :organizer]) do
        message "must be :member or :organizer (use transfer_ownership to change the owner)"
      end

      change Huddlz.Communities.GroupMember.Changes.NotifyRoleChanged
    end

    update :set_role do
      description """
      Internal helper used by Group.:transfer_ownership to swap roles
      without the :change_role validation. Always forbidden by policy —
      callers must pass `authorize?: false`.
      """

      accept [:role]
      require_atomic? false
    end

    create :join_group do
      change Huddlz.Communities.Changes.RequireActiveGroup
      change {Huddlz.Accounts.AccountLifecycleLock, participants: [:actor]}
      description "Join a group as a regular member as the current actor"

      argument :group_id, :uuid do
        allow_nil? false
      end

      argument :source, Huddlz.Communities.JoinSource do
        description "The page or email the join came from. Optional; left out, the join has no source."
      end

      change manage_relationship(:group_id, :group, type: :append)
      change relate_actor(:user)
      change set_attribute(:role, :member)
      change set_attribute(:join_source, arg(:source))
      change Huddlz.Communities.GroupMember.Changes.NotifyJoined
    end

    destroy :leave_group do
      description "Leave a group (member removes themselves; owners must transfer ownership first)"
      require_atomic? false

      validate attribute_does_not_equal(:role, :owner), message: @owner_leave_message

      change {Huddlz.Accounts.AccountLifecycleLock, participants: [:user_id]}
      change before_action(&GroupLock.reserve_for_leave/2)
      change get_and_lock("FOR UPDATE")

      # A transfer can commit after the initial validation and authorization.
      validate attribute_does_not_equal(:role, :owner),
        before_action?: true,
        message: @owner_leave_message

      change Huddlz.Communities.GroupMember.Changes.CloseDropInReminder
      change Huddlz.Communities.GroupMember.Changes.ReleaseMembersOnlySpots
    end

    read :read_roster do
      description "Look up a visible roster entry for membership management."
      filter expr(is_nil(user.suspended_at))
    end

    read :get_by_group do
      description "Get all members of a group"

      argument :group_id, :uuid do
        allow_nil? false
      end

      filter expr(group_id == ^arg(:group_id) and is_nil(user.suspended_at))
    end

    read :get_by_user do
      description "Get all group memberships for the current actor"
      filter expr(user_id == ^actor(:id))
    end

    read :get_in_group do
      description "Get the current actor's membership row in a specific group, or nil. Used by UIs to render member/organizer state."
      get? true

      argument :group_id, :uuid do
        allow_nil? false
      end

      filter expr(group_id == ^arg(:group_id) and user_id == ^actor(:id))
    end
  end

  policies do
    # Background maintenance retains its existing policies. A signed-in
    # actor must prove address ownership before mutating community data.
    policy [action_type([:create, :update, :destroy]), actor_present()] do
      authorize_if Huddlz.Accounts.Checks.ConfirmedActor
    end

    # Owners may add members or organizers; organizers may add regular
    # members only. Granting the organizer role is owner-only (mirroring
    # :change_role), so an organizer cannot escalate a confederate — or
    # themselves — into the organizer tier.
    policy action(:add_member) do
      authorize_if GroupOwner
      forbid_if expr(^arg(:role) == "organizer")
      authorize_if GroupOrganizer
    end

    # Internal-only — must be called with `authorize?: false`.
    policy action(:add_owner) do
      forbid_if always()
    end

    policy action(:accept_invitation) do
      forbid_if always()
    end

    # Owners may remove organizers or members, but never the owner. Organizers
    # may remove regular members only.
    policy action(:remove_member) do
      forbid_unless expr(group_id == ^arg(:group_id) and user_id == ^arg(:user_id))
      forbid_if expr(role == :owner)
      authorize_if expr(group.owner_id == ^actor(:id))
      forbid_if expr(role != :member)

      authorize_if expr(
                     exists(group.group_members, user_id == ^actor(:id) and role == :organizer)
                   )
    end

    # Group owners can change a member's role, but never their own.
    policy action(:change_role) do
      forbid_if expr(user_id == ^actor(:id))
      authorize_if expr(group.owner_id == ^actor(:id))
    end

    # Internal-only — must be called with `authorize?: false`.
    policy action(:set_role) do
      forbid_if always()
    end

    # The remove-by-ids wrapper authorizes by delegating to :remove_member
    # internally. Allow any authenticated actor through this gate; the inner
    # destroy is the real check.
    policy action(:remove_member_by_ids) do
      authorize_if actor_present()
    end

    # Users can join public groups
    policy action(:join_group) do
      description "Allow users to join public groups"
      authorize_if PublicGroup
    end

    # Users can leave groups they belong to, except group owners — owners must
    # transfer ownership (Group.:transfer_ownership) before they can leave.
    # Without this guard, an owner deleting their :owner membership row leaves
    # the group in an inconsistent state (owner_id still set, but owner is no
    # longer a member) and locks the owner out of their own private group on
    # subsequent reads (Group :read requires public OR member relationship).
    policy action(:leave_group) do
      description "Members can leave a group; owners must transfer ownership first"
      forbid_if expr(role == :owner)
      # User must be the member being removed
      authorize_if relates_to_actor_via(:user)
    end

    policy action([:get_by_group, :read_roster]) do
      authorize_if expr(group.owner_id == ^actor(:id))
      authorize_if expr(exists(group.group_members, user_id == ^actor(:id)))
    end

    policy action(:get_by_user) do
      description "Users can read their own memberships"
      authorize_if actor_present()
    end

    policy action(:get_in_group) do
      description "Users can look up their own membership in any group"
      authorize_if actor_present()
    end

    policy action(:read) do
      description "Default read — only your own membership records"
      authorize_if relates_to_actor_via(:user)
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :role, :atom do
      allow_nil? false
      public? true
      default :member
      constraints one_of: [:owner, :organizer, :member]
    end

    # Where a self-join came from. For the admin overview only: not public,
    # so members, organizers and the APIs never see it.
    attribute :join_source, Huddlz.Communities.JoinSource

    create_timestamp :created_at
  end

  relationships do
    belongs_to :group, Huddlz.Communities.Group do
      read_action :read_with_archived
      attribute_type :uuid
      allow_nil? false
      primary_key? false
    end

    belongs_to :user, Huddlz.Accounts.User do
      read_action :read_for_others
      attribute_type :uuid
      allow_nil? false
      primary_key? false
    end
  end

  identities do
    identity :unique_group_user, [:group_id, :user_id]
  end
end
