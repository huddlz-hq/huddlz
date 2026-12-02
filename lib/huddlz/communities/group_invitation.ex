defmodule Huddlz.Communities.GroupInvitation do
  @moduledoc """
  An invitation for a person to join a private group.

  Invitations deliberately remain separate from `GroupMember`: membership is
  only created after the invited person accepts.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Communities,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Huddlz.Communities.ActivityLog],
    extensions: [AshPaperTrail.Resource]

  postgres do
    table "group_invitations"
    repo Huddlz.Repo

    references do
      reference :group, on_delete: :delete
      reference :invitee, on_delete: :delete
      reference :inviter, on_delete: :delete
    end

    custom_indexes do
      index [:group_id, :invitee_id],
        unique: true,
        where: "status = 'pending'",
        name: "group_invitations_unique_pending_index",
        message: "This person already has a pending invitation to this group.",
        error_fields: [:invitee_id]

      index [:group_id, :email],
        unique: true,
        where: "status = 'pending'",
        name: "group_invitations_unique_pending_email_index",
        message: "This person already has a pending invitation to this group.",
        error_fields: [:email]

      index [:invitee_id, :status, :inserted_at]
      index [:group_id, :status, :inserted_at]
    end
  end

  alias Huddlz.Communities.GroupInvitation.Changes.Accept
  alias Huddlz.Communities.GroupInvitation.Changes.Announce
  alias Huddlz.Communities.GroupInvitation.Changes.ExpirePrevious
  alias Huddlz.Communities.GroupInvitation.Changes.LockAccounts
  alias Huddlz.Communities.GroupInvitation.Changes.LockPending
  alias Huddlz.Communities.GroupInvitation.Changes.SetExpiration
  alias Huddlz.Communities.GroupInvitation.Checks.InviteeIsNotMember
  alias Huddlz.Communities.GroupInvitation.Preparations.LoadPendingDetails
  alias Huddlz.Communities.GroupInvitation.Validations.GroupIsPrivate
  alias Huddlz.Communities.GroupInvitation.Validations.PendingAndCurrent
  alias Huddlz.Communities.GroupMember.Checks.GroupOrganizer
  alias Huddlz.Communities.GroupMember.Checks.GroupOwner

  paper_trail do
    change_tracking_mode :snapshot
    store_action_name? true
    reference_source? false
    sensitive_attributes :ignore
    ignore_attributes [:inserted_at, :updated_at, :email]
    belongs_to_actor :actor, Huddlz.Accounts.User, domain: Huddlz.Accounts, on_delete: :nilify
    metadata :impersonation_id, :uuid
    metadata :impersonator_id, :uuid
    metadata :automatic?, :boolean
    version_extensions authorizers: [Ash.Policy.Authorizer]
    mixin {Huddlz.Audit.Version, :mixin, []}
  end

  actions do
    defaults [:read]

    create :invite do
      change Huddlz.Communities.Changes.RequireActiveGroup
      change LockAccounts
      description "Invite a person by account or email to a private group."

      argument :group_id, :uuid, allow_nil?: false
      argument :invitee_id, :uuid
      argument :email, :ci_string

      validate present(:email) do
        where absent(:invitee_id)
        message "Enter an email address."
      end

      validate absent(:email) do
        where present(:invitee_id)
        message "Invite by account or by email, not both."
      end

      validate match(:email, ~r/^[^\s]+@[^\s]+$/) do
        where present(:email)
        message "Enter a valid email address."
      end

      argument :role, :atom do
        allow_nil? false
        default :member
        constraints one_of: [:member, :organizer]
      end

      change Huddlz.Communities.GroupInvitation.Changes.ResolveRecipient
      change ExpirePrevious
      change manage_relationship(:group_id, :group, type: :append)
      change relate_actor(:inviter)
      change set_attribute(:role, arg(:role))
      change SetExpiration
      validate GroupIsPrivate, only_when_valid?: true
      validate InviteeIsNotMember, only_when_valid?: true, before_action?: true
      change Huddlz.Communities.GroupInvitation.Changes.QueueEmail
      change Announce
    end

    action :open_email_invitation, :struct do
      constraints instance_of: __MODULE__
      argument :token, :string, allow_nil?: false, sensitive?: true
      run Huddlz.Communities.GroupInvitation.OpenEmailInvitation
    end

    update :claim do
      change Huddlz.Communities.Changes.RequireActiveGroup
      change {LockAccounts, include_inviter?: true}
      change {Huddlz.Accounts.AccountLifecycleLock, participants: [:actor]}
      description "Bind an email invitation to its recipient before they respond."
      accept []
      require_atomic? false
      argument :token, :string, allow_nil?: false, sensitive?: true
      validate PendingAndCurrent
      change {LockPending, expiration: :future}
      change Huddlz.Communities.GroupInvitation.Changes.Claim
      change Announce
    end

    update :deliver_to_account do
      description """
      Bring a pending invitation to the actor's account once the actor has
      confirmed the address it was sent to: bind it if it is not bound, and
      tell the account about it if it has not been told. An invitation that
      cannot reach the actor is left as it is.
      """

      accept []
      require_atomic? false
      change {LockAccounts, include_inviter?: true}
      change Huddlz.Communities.GroupInvitation.Changes.DeliverToAccount
      change Announce
    end

    update :retain_invitation_offer do
      description "Carry the winning offer onto the account’s existing invitation under the group lock."
      accept [:role, :inviter_id, :expires_at]
    end

    read :mine do
      description "List invitations addressed to the current actor."
      filter expr(invitee_id == ^actor(:id) and invitee_confirmed? and status != :superseded)
      prepare build(sort: [inserted_at: :desc])
    end

    read :get_mine do
      description "Get one invitation addressed to the current actor."
      get? true

      argument :id, :uuid, allow_nil?: false
      filter expr(id == ^arg(:id) and invitee_id == ^actor(:id) and invitee_confirmed?)
    end

    read :for_group do
      description "List invitations for a group the actor organizes."

      argument :group_id, :uuid, allow_nil?: false
      filter expr(group_id == ^arg(:group_id))
      prepare build(sort: [inserted_at: :desc])
    end

    read :pending_for_user do
      description "Pending, current invitations addressed to the actor — backs the Invites tab."

      filter expr(
               invitee_id == ^actor(:id) and invitee_confirmed? and status == :pending and
                 expires_at > now()
             )

      prepare build(sort: [inserted_at: :desc])

      prepare LoadPendingDetails

      pagination keyset?: true,
                 offset?: true,
                 countable: true,
                 required?: false,
                 default_limit: 20
    end

    action :count_pending_for_user, :integer do
      description "Count pending, current invitations addressed to the actor."

      run fn _input, context ->
        __MODULE__
        |> Ash.Query.for_read(:pending_for_user, %{}, actor: context.actor)
        |> Ash.count()
      end
    end

    update :accept do
      change Huddlz.Communities.Changes.RequireActiveGroup
      change LockAccounts
      change {Huddlz.Accounts.AccountLifecycleLock, participants: [:actor, :invitee_id]}
      description "Accept a current pending invitation and grant membership once."
      accept []
      require_atomic? false

      validate PendingAndCurrent
      change {LockPending, expiration: :future}
      change Accept
    end

    update :decline do
      change LockAccounts
      description "Decline a current pending invitation."
      accept []
      require_atomic? false

      validate PendingAndCurrent
      change {LockPending, expiration: :future}
      change set_attribute(:status, :declined)
      change set_attribute(:responded_at, &DateTime.utc_now/0)
    end

    update :revoke do
      change LockAccounts
      description "Revoke a pending invitation before it is accepted."
      accept []
      require_atomic? false

      validate attribute_equals(:status, :pending) do
        message "is no longer pending"
      end

      change {LockPending, expiration: :future}
      change set_attribute(:status, :revoked)
      change set_attribute(:responded_at, &DateTime.utc_now/0)
    end

    update :expire do
      change LockAccounts
      description "Record that a pending invitation has reached its expiration time."
      accept []
      require_atomic? false
      change Huddlz.Audit.MarkAutomatic

      validate attribute_equals(:status, :pending) do
        message "is no longer pending"
      end

      validate compare(:expires_at, less_than_or_equal_to: &DateTime.utc_now/0) do
        message "has not expired"
      end

      change {LockPending, expiration: :past}
      change set_attribute(:status, :expired)
      change set_attribute(:responded_at, &DateTime.utc_now/0)
    end

    destroy :destroy do
      description "System-only: remove invitations when an account is deleted."
    end
  end

  policies do
    policy action([:destroy, :retain_invitation_offer]) do
      forbid_if always()
    end

    policy action([:accept, :decline, :deliver_to_account, :invite, :revoke]) do
      authorize_if Huddlz.Accounts.Checks.ConfirmedActor
    end

    policy action(:open_email_invitation) do
      authorize_if actor_present()
    end

    policy action(:claim) do
      authorize_if Huddlz.Communities.GroupInvitation.Checks.EmailRecipient
    end

    policy action(:invite) do
      authorize_if GroupOwner
      forbid_if expr(^arg(:role) == :organizer)
      authorize_if GroupOrganizer
    end

    policy action([:mine, :get_mine, :pending_for_user, :count_pending_for_user]) do
      authorize_if actor_present()
    end

    policy action(:for_group) do
      authorize_if expr(group.owner_id == ^actor(:id))

      authorize_if expr(
                     exists(
                       group.group_members,
                       user_id == ^actor(:id) and role == :organizer
                     )
                   )
    end

    policy action([:accept, :decline]) do
      authorize_if expr(invitee_id == ^actor(:id))
    end

    policy action(:revoke) do
      authorize_if expr(group.owner_id == ^actor(:id))
      forbid_if expr(role == :organizer)

      authorize_if expr(
                     exists(
                       group.group_members,
                       user_id == ^actor(:id) and role == :organizer
                     )
                   )
    end

    policy action(:expire) do
      authorize_if expr(invitee_id == ^actor(:id))
      authorize_if expr(group.owner_id == ^actor(:id))

      authorize_if expr(
                     exists(
                       group.group_members,
                       user_id == ^actor(:id) and role == :organizer
                     )
                   )
    end

    policy action(:read) do
      authorize_if expr(invitee_id == ^actor(:id) and invitee_confirmed?)
      authorize_if expr(group.owner_id == ^actor(:id))

      authorize_if expr(
                     exists(
                       group.group_members,
                       user_id == ^actor(:id) and role == :organizer
                     )
                   )
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :email, :ci_string do
      allow_nil? false
      sensitive? true
    end

    attribute :role, :atom do
      allow_nil? false
      public? true
      default :member
      constraints one_of: [:member, :organizer]
    end

    attribute :status, :atom do
      allow_nil? false
      public? true
      default :pending

      constraints one_of: [
                    :pending,
                    :accepted,
                    :declined,
                    :revoked,
                    :expired,
                    :superseded,
                    :already_member
                  ]
    end

    attribute :expires_at, :utc_datetime_usec do
      allow_nil? false
      public? true
    end

    attribute :responded_at, :utc_datetime_usec do
      allow_nil? true
      public? true
    end

    attribute :announced_at, :utc_datetime_usec do
      description "When the bound account was told about the invitation in the app."
    end

    attribute :link_opened_at, :utc_datetime_usec do
      description "When an account opened the link emailed to the invited address."
    end

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :group, Huddlz.Communities.Group do
      read_action :read_with_archived
      attribute_type :uuid
      allow_nil? false
    end

    belongs_to :invitee, Huddlz.Accounts.User do
      read_action :read_for_others
      attribute_type :uuid
    end

    belongs_to :inviter, Huddlz.Accounts.User do
      read_action :read_for_others
      attribute_type :uuid
      allow_nil? false
    end
  end

  calculations do
    calculate :invitee_confirmed?, :boolean, expr(not is_nil(invitee.confirmed_at)) do
      description """
      Whether the bound account has confirmed its address. An account sees
      its invitations, and organizers see it as the recipient, only once it has.
      """
    end
  end
end
