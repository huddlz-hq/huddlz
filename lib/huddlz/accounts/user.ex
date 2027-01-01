defmodule Huddlz.Accounts.User do
  @moduledoc """
  User resource with authentication capabilities and role-based permissions.
  """

  require Logger

  alias Huddlz.Accounts.Checks.ImpersonatedActor
  alias Huddlz.Accounts.User.Changes.EmailChangeStep
  alias Huddlz.Accounts.User.Changes.LimitResends
  alias Huddlz.NameRules
  alias Huddlz.RateLimit.Keys

  @email_pattern ~r/^[^\s]+@[^\s]+$/
  @reporters_to_pause 3

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Accounts,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [
      Huddlz.Accounts.SuspensionEvents,
      Huddlz.Accounts.AccessEvents,
      Huddlz.Communities.ChatEvents,
      Ash.Notifier.PubSub
    ],
    extensions: [AshPaperTrail.Resource, AshAuthentication, AshGraphql.Resource, AshRateLimiter],
    data_layer: AshPostgres.DataLayer

  graphql do
    type :user

    queries do
      read_one :me, :me
    end

    mutations do
      update :update_display_name, :update_display_name
      update :update_home_location, :update_home_location
      update :change_password, :change_password
      update :change_email, :change_email
      update :resend_confirmation, :resend_confirmation
      update :update_notification_preferences, :update_notification_preferences
      update :update_theme_preference, :update_theme_preference
      update :agree_to_rules_check, :agree_to_rules_check
      update :withdraw_rules_check_agreement, :withdraw_rules_check_agreement
    end
  end

  # Rate limits on the auth actions, enforced at the action layer (see
  # `Huddlz.RateLimit` and `Huddlz.RateLimit.Keys`). Read from `:auth_rate_limits` at
  # COMPILE time (the DSL needs literal values), so retuning the limits requires a
  # recompile/redeploy, not just a runtime config change. Defaults below apply if unset.
  @sign_in_rate_limit Application.compile_env(:huddlz, [:auth_rate_limits, :sign_in],
                        limit: 10,
                        per: :timer.minutes(1)
                      )
  @register_rate_limit Application.compile_env(:huddlz, [:auth_rate_limits, :register],
                         limit: 5,
                         per: :timer.minutes(1)
                       )
  @network_sign_ups_rate_limit Application.compile_env(
                                 :huddlz,
                                 [:auth_rate_limits, :network_sign_ups],
                                 limit: 20,
                                 per: :timer.hours(24)
                               )
  @password_reset_rate_limit Application.compile_env(
                               :huddlz,
                               [:auth_rate_limits, :password_reset],
                               limit: 3,
                               per: :timer.hours(1)
                             )
  @delete_account_rate_limit Application.compile_env(
                               :huddlz,
                               [:auth_rate_limits, :delete_account],
                               limit: 5,
                               per: :timer.minutes(5)
                             )

  authentication do
    add_ons do
      log_out_everywhere do
        apply_on_password_change? true
      end

      confirmation :confirm_new_user do
        monitor_fields [:email]
        confirm_on_create? true
        confirm_on_update? false
        require_interaction? true
        # Links last three days; see Huddlz.Accounts.Confirmation.
        token_lifetime {3, :days}
        confirmed_at_field :confirmed_at
        auto_confirm_actions [:reset_password_with_token]
        sender Huddlz.Accounts.User.Senders.SendNewUserConfirmationEmail
      end
    end

    tokens do
      enabled? true
      token_resource Huddlz.Accounts.Token
      signing_secret Huddlz.Secrets
      token_lifetime {Application.compile_env!(:huddlz, :sign_in_days), :days}
      store_all_tokens? true
      require_token_presence_for_authentication? true
    end

    strategies do
      password :password do
        identity_field :email
        hash_provider AshAuthentication.BcryptProvider
        sign_in_token_via_post? true

        resettable do
          sender Huddlz.Accounts.User.Senders.SendPasswordResetEmail
          # these configurations will be the default in a future release
          password_reset_action_name :reset_password_with_token
          request_password_reset_action_name :request_password_reset_token
        end
      end

      api_key :api_key do
        api_key_relationship :valid_api_keys
        api_key_hash_attribute :api_key_hash
      end
    end
  end

  paper_trail do
    change_tracking_mode :snapshot
    store_action_name? true
    reference_source? false
    sensitive_attributes :ignore

    ignore_actions [:forget_held_inbox]

    ignore_attributes [
      :inserted_at,
      :updated_at,
      :email,
      :display_name,
      :hashed_password,
      :confirmed_at,
      :pending_email_change,
      :email_change_resends,
      :confirmation_resends,
      :home_location,
      :home_latitude,
      :home_longitude,
      :home_time_zone,
      :legal_terms_accepted_at,
      :legal_documents_version
    ]

    belongs_to_actor :actor, Huddlz.Accounts.User, domain: Huddlz.Accounts, on_delete: :nilify
    metadata :impersonation_id, :uuid
    metadata :impersonator_id, :uuid
    metadata :automatic?, :boolean
    version_extensions authorizers: [Ash.Policy.Authorizer]
    mixin {Huddlz.Audit.Version, :mixin, []}
  end

  postgres do
    table "users"
    migration_defaults coming_up_times: "[10_080]", reminder_times: "[1440, 60]"
    repo Huddlz.Repo
    identity_wheres_to_sql unique_email: "email IS NOT NULL"

    custom_indexes do
      index "email gin_trgm_ops", name: "users_email_gin_index", using: "GIN"
      index [:held_inbox], where: "held_inbox IS NOT NULL"
    end
  end

  rate_limit do
    backend Huddlz.RateLimit

    action :sign_in_with_password,
      limit: @sign_in_rate_limit[:limit],
      per: @sign_in_rate_limit[:per],
      key: &Keys.sign_in/2,
      on: :before_transaction

    action :register_with_password,
      limit: @register_rate_limit[:limit],
      per: @register_rate_limit[:per],
      key: &Keys.register/2,
      on: :before_transaction

    action :request_password_reset_token,
      limit: @password_reset_rate_limit[:limit],
      per: @password_reset_rate_limit[:per],
      key: &Keys.password_reset/2,
      on: :before_transaction

    action :delete_account,
      limit: @delete_account_rate_limit[:limit],
      per: @delete_account_rate_limit[:per],
      key: &Keys.delete_account/2,
      on: :before_transaction
  end

  actions do
    defaults [:read]

    update :confirm do
      accept [:email]
      require_atomic? false
      argument :confirm, :string, allow_nil?: false, sensitive?: true
      metadata :token, :string, allow_nil?: false

      change get_and_lock(:for_update)

      validate Huddlz.Accounts.User.Validations.ConfirmationLinkIsCurrent do
        before_action? true
      end

      change AshAuthentication.AddOn.Confirmation.ConfirmChange
      change Huddlz.Accounts.User.Changes.RequireCurrentConfirmationAddress
      change Huddlz.Accounts.User.Changes.RefuseBarredInbox
      change AshAuthentication.GenerateTokenChange
      change Huddlz.Accounts.User.Changes.QueueConfirmedInvitations
      change Huddlz.Accounts.User.Changes.DiscardConfirmationLinks
      change Huddlz.Accounts.User.Changes.ConsumeConfirmationDestination
    end

    update :remember_confirmation_destination do
      accept []
      require_atomic? false
      argument :destination, :string, allow_nil?: false, constraints: [max_length: 2048]
      change get_and_lock(:for_update)
      change Huddlz.Accounts.User.Changes.RememberConfirmationDestination
    end

    update :resend_confirmation do
      description """
      Send the confirmation email again, to the account's current address.
      Refused for a confirmed account, and limited to one a minute and five
      an hour per account.
      """

      accept []
      require_atomic? false

      validate absent(:confirmed_at) do
        message "this address is already confirmed"
      end

      change LimitResends
      change Huddlz.Accounts.User.Changes.ResendConfirmation
    end

    update :record_confirmation_resend do
      accept []
      require_atomic? false
      change get_and_lock(:for_update)

      change fn changeset, _context ->
        Ash.Changeset.before_action(
          changeset,
          &LimitResends.record/1
        )
      end
    end

    read :read_for_others do
      description """
      How other people read a person: the read every relationship pointing
      at a user goes through. A suspended account reads as "Suspended
      account" with no picture, except to administrators.
      """

      prepare Huddlz.Accounts.User.Preparations.NeutralizeSuspended
    end

    read :public_profile do
      description "Slim, public-facing profile shape used on relationships exposed via the API."
      prepare build(select: [:id, :display_name], load: [:current_profile_picture_url])
    end

    read :me do
      description "Read the current actor's profile."
      get? true
      filter expr(id == ^actor(:id))
      prepare build(load: [:current_profile_picture_url])
    end

    create :create do
      # For testing/seeding only - use authentication actions in production
      primary? true
      accept [:email, :display_name, :role, :confirmed_at, :hashed_password]
    end

    read :get_by_subject do
      description "Get a user by the subject claim in a JWT"
      argument :subject, :string, allow_nil?: false
      get? true
      prepare AshAuthentication.Preparations.FilterBySubject
    end

    read :administrators do
      description "System-only: the staff to tell when something needs them"
      filter expr(is_admin)
    end

    read :get_by_email do
      description "Looks up a user by their email"
      get? true

      argument :email, :ci_string do
        allow_nil? false
      end

      filter expr(email == ^arg(:email))
    end

    read :search do
      description "Searches for users by part of their name or email, in any case"

      argument :query, :ci_string do
        constraints allow_empty?: true
        default ""
      end

      argument :suspended, :boolean do
        description "List suspended accounts (the review queue) instead of the active ones"
        default false
      end

      filter expr(
               (contains(email, ^arg(:query)) or contains(display_name, ^arg(:query))) and
                 is_nil(suspended_at) == not (^arg(:suspended))
             )

      pagination offset?: true, countable: true, required?: false, default_limit: 50

      prepare Huddlz.Accounts.User.Preparations.AdminOnlySearch
    end

    action :count_search, :integer do
      description "Count the accounts matching an administrator's search"

      argument :query, :ci_string do
        allow_nil? false
        constraints allow_empty?: true
        default ""
      end

      argument :suspended, :boolean, default: false

      run fn input, context ->
        __MODULE__
        |> Ash.Query.for_read(:search, input.arguments, actor: context.actor)
        |> Ash.count()
      end
    end

    update :update_display_name do
      description "Update a user's display_name"
      accept [:display_name]

      validate present(:display_name), message: "is required"
      validate string_length(:display_name, min: 1, max: 70)
    end

    update :update_home_location do
      description "Update a user's home location for search pre-fill"
      accept [:home_location, :home_latitude, :home_longitude, :home_time_zone]
      require_atomic? false
      validate {Huddlz.TimeZone.Validation, attribute: :home_time_zone, allow_nil?: true}
    end

    update :update_role do
      description "Update a user's role"
      require_atomic? false
      accept [:role]

      # Refuse self-role-change so an admin can't demote themselves and lock
      # themselves out of `/admin`. A nil actor (system call with
      # `authorize?: false`) is allowed through; the UI never sends one.
      validate fn changeset, %{actor: actor} ->
        cond do
          is_nil(actor) ->
            :ok

          actor.id == changeset.data.id ->
            {:error, field: :role, message: "can't change your own role"}

          true ->
            :ok
        end
      end

      change after_action(fn changeset, user, %{actor: actor} ->
               previous_role = changeset.data.role

               cond do
                 previous_role == user.role ->
                   :ok

                 # Skip only on actor-self updates. A nil actor (system call with
                 # `authorize?: false`) intentionally falls through and notifies.
                 actor && actor.id == user.id ->
                   :ok

                 true ->
                   payload = %{
                     "new_role" => Atom.to_string(user.role),
                     "previous_role" => Atom.to_string(previous_role)
                   }

                   case Huddlz.Notifications.deliver(
                          user,
                          :account_role_changed,
                          payload
                        ) do
                     {:ok, _job} ->
                       :ok

                     {:error, reason} ->
                       Logger.error(
                         "Failed to enqueue account-role-changed notification: #{inspect(reason)}"
                       )
                   end
               end

               {:ok, user}
             end)
    end

    update :suspend do
      description """
      Suspend an account: access ends everywhere at once and stays off until an
      administrator restores it. Requires a reason, recorded with who acted and
      when. Administrators cannot suspend themselves or other administrators.
      """

      require_atomic? false
      accept []

      argument :reason, :string do
        constraints max_length: 500, trim?: true
      end

      validate present(:reason) do
        message "Say why. The reason stays with the account until it is restored."
      end

      validate absent(:suspended_at) do
        message "is already suspended"
      end

      change set_attribute(:suspension_reason, arg(:reason))
      change set_attribute(:suspended_at, &DateTime.utc_now/0)
      # Written even if the account was read before the person asked for one.
      change atomic_update(:pending_email_change, expr(nil))
      change {Huddlz.Accounts.AccountLifecycleLock, exclusive?: true, participants: [:actor]}
      change relate_actor(:suspended_by)
      change Huddlz.Accounts.User.Changes.Suspend
    end

    update :restore do
      description """
      Restore a suspended account so the person can sign in again from scratch.
      Only for a suspension judged mistaken. Revoked sessions and API keys stay
      revoked; released spots are not rebooked.
      """

      require_atomic? false
      accept []

      validate present(:suspended_at) do
        message "is not suspended"
      end

      change set_attribute(:suspension_reason, nil)
      change set_attribute(:suspended_at, nil)
      change set_attribute(:suspended_by_id, nil)
      # Suspending drops one too, but accounts suspended before it did have theirs.
      # Restoring again from a page left open keeps one asked for since.
      change get_and_lock(:for_update)

      change before_action(fn
               %{data: %{suspended_at: nil}} = changeset, _context ->
                 changeset

               changeset, _context ->
                 Ash.Changeset.atomic_update(changeset, :pending_email_change, nil)
             end)
    end

    update :delete_account do
      description """
      Delete the actor's own account after they confirm their password. The
      row is anonymized rather than removed, so shared history keeps its
      author; see `Huddlz.Accounts.User.Changes.DeleteAccount`.
      """

      require_atomic? false
      accept []
      argument :current_password, :string, sensitive?: true, allow_nil?: false

      validate present(:current_password), message: "Enter your password to delete your account."

      validate absent(:deleted_at) do
        message "is already deleted"
      end

      # The lifecycle lock orders group ties, attendance and suspension.
      # The partial email index lets anonymization use this same row lock.
      change {Huddlz.Accounts.AccountLifecycleLock, exclusive?: true}
      change get_and_lock("FOR NO KEY UPDATE")

      # The request may have been signed in just before the suspension.
      validate absent(:suspended_at) do
        before_action? true
        message "is suspended"
      end

      validate {AshAuthentication.Strategy.Password.PasswordValidation,
                strategy_name: :password, password_argument: :current_password} do
        before_action? true
        where present(:current_password)
      end

      change Huddlz.Accounts.User.Changes.DeleteAccount
    end

    update :forget_held_inbox do
      description "System-only: let go of a deleted account's inbox once nothing can hold it"
      accept []
      change set_attribute(:held_inbox, nil)
    end

    update :update_theme_preference do
      description "Choose whether huddlz follows the device appearance or stays light or dark"
      accept [:theme_preference]
    end

    update :agree_to_rules_check do
      description """
      Agree that an AI service reads what this person writes to others
      before it's sent. Without this they can't send anything that gets checked.
      """

      accept []
      change set_attribute(:rules_check_agreed_at, &DateTime.utc_now/0)
    end

    update :withdraw_rules_check_agreement do
      description "Take that agreement back. Nothing more they write is read or sent until they agree again."
      accept []
      change set_attribute(:rules_check_agreed_at, nil)
    end

    update :update_notification_preferences do
      description "Merge a partial map of trigger overrides onto the user's notification_preferences."
      require_atomic? false

      argument :preferences, :map, allow_nil?: false

      validate Huddlz.Accounts.User.Validations.NotificationPreferences do
        only_when_valid? true
      end

      # A page can be open while its person unsubscribes from an email. Merge
      # onto the locked row, not onto what the page last read.
      change get_and_lock(:for_update)

      change before_action(fn changeset, _context ->
               Ash.Changeset.force_change_attribute(
                 changeset,
                 :notification_preferences,
                 Map.merge(
                   changeset.data.notification_preferences || %{},
                   Ash.Changeset.get_argument(changeset, :preferences)
                 )
               )
             end)
    end

    update :update_push_preferences do
      description "Merge a partial map of trigger overrides onto the user's push_preferences."
      accept []
      require_atomic? false

      argument :preferences, :map, allow_nil?: false

      validate Huddlz.Accounts.User.Validations.PushPreferences

      # The app saves each switch as it is flipped, so two can arrive at once.
      # Merge onto the locked row and neither is lost.
      change get_and_lock(:for_update)

      change before_action(fn changeset, _context ->
               Ash.Changeset.force_change_attribute(
                 changeset,
                 :push_preferences,
                 Map.merge(
                   changeset.data.push_preferences,
                   Ash.Changeset.get_argument(changeset, :preferences)
                 )
               )
             end)
    end

    update :choose_times do
      description "Choose how long before a huddl to hear about it, in minutes: before RSVPing and after."
      accept [:coming_up_times, :reminder_times]
      require_atomic? false

      validate {Huddlz.Accounts.User.Validations.TimesAhead, attribute: :coming_up_times}
      validate {Huddlz.Accounts.User.Validations.TimesAhead, attribute: :reminder_times}
    end

    update :change_email do
      description "Request an email change requiring approval from both inboxes."
      require_atomic? false
      accept []
      argument :email, :ci_string, allow_nil?: false
      argument :current_password, :string, sensitive?: true, allow_nil?: false

      validate match(:email, @email_pattern), message: "Enter a valid email address."
      validate present(:current_password), message: "Current password is required."
      change get_and_lock(:for_update)

      # The request may have been signed in just before the suspension.
      validate absent(:suspended_at) do
        before_action? true
        message "is suspended"
      end

      validate {AshAuthentication.Strategy.Password.PasswordValidation,
                strategy_name: :password, password_argument: :current_password} do
        before_action? true
        where present(:current_password)
      end

      change {EmailChangeStep, step: :request}
    end

    update :resend_email_change do
      accept []
      require_atomic? false
      argument :request_id, :uuid, allow_nil?: false
      change get_and_lock(:for_update)
      change {EmailChangeStep, step: :resend}
    end

    update :cancel_email_change do
      accept []
      require_atomic? false
      argument :request_id, :uuid, allow_nil?: false
      change get_and_lock(:for_update)
      change {EmailChangeStep, step: :cancel}
    end

    update :report_email_change do
      accept []
      require_atomic? false
      argument :token, :string, allow_nil?: false, sensitive?: true
      change get_and_lock(:for_update)
      change {EmailChangeStep, step: :report}
    end

    update :approve_email_change do
      accept []
      require_atomic? false
      argument :token, :string, allow_nil?: false, sensitive?: true
      change get_and_lock(:for_update)
      change {EmailChangeStep, step: :approve}
      change Huddlz.Accounts.User.Changes.RefuseBarredInbox
    end

    update :change_password do
      # Use this action to allow users to change their password by providing
      # their current password and a new password.

      require_atomic? false
      accept []
      argument :current_password, :string, sensitive?: true, allow_nil?: false

      argument :password, :string,
        sensitive?: true,
        allow_nil?: false,
        constraints: [min_length: 8]

      argument :password_confirmation, :string, sensitive?: true, allow_nil?: false

      validate confirm(:password, :password_confirmation)

      validate present(:current_password) do
        message "Current password is required."
      end

      validate {AshAuthentication.Strategy.Password.PasswordValidation,
                strategy_name: :password, password_argument: :current_password} do
        where present(:current_password)
      end

      change {AshAuthentication.Strategy.Password.HashPasswordChange, strategy_name: :password}

      change Huddlz.Accounts.User.Changes.NotifyPasswordChanged
    end

    update :set_password do
      # Use this action to allow users to set their password when they don't have one yet.

      require_atomic? false
      accept []

      argument :password, :string,
        sensitive?: true,
        allow_nil?: false,
        constraints: [min_length: 8]

      argument :password_confirmation, :string, sensitive?: true, allow_nil?: false

      validate confirm(:password, :password_confirmation)

      change {AshAuthentication.Strategy.Password.HashPasswordChange, strategy_name: :password}
    end

    read :sign_in_with_password do
      description "Attempt to sign in using a email and password."
      get? true

      argument :email, :ci_string do
        description "The email to use for retrieving the user."
      end

      argument :password, :string do
        description "The password to check for the matching user."
        sensitive? true
      end

      validate present(:password) do
        message "Password is required."
      end

      validate present(:email) do
        message "Email is required."
      end

      validate match(:email, @email_pattern) do
        message "Enter a valid email address."
      end

      # validates the provided email and password and generates a token
      prepare AshAuthentication.Strategy.Password.SignInPreparation

      metadata :token, :string do
        description "A JWT that can be used to authenticate the user."
        allow_nil? false
      end
    end

    create :register_with_password do
      description "Register a new user with a email and password."
      accept [:email, :display_name]

      argument :legal_acceptance, :boolean do
        description "Whether the user affirmatively accepted the current legal documents."
        allow_nil? false
        default false
      end

      argument :password, :string do
        description "The proposed password for the user, in plain text."
        allow_nil? false
        constraints min_length: 8
        sensitive? true
      end

      argument :password_confirmation, :string do
        description "The proposed password for the user (again), in plain text."
        allow_nil? false
        sensitive? true
      end

      argument :bot_check, :string do
        description "What the bot check on the sign-up page answered."
      end

      change Huddlz.Accounts.User.Changes.TurnAwayBots

      # `rate_limit` above takes each action once, and it counts emails there. This
      # comes after the bot check, so a bot can't use up its neighbours' sign-ups.
      change {AshRateLimiter.Change,
              limit: @network_sign_ups_rate_limit[:limit],
              per: @network_sign_ups_rate_limit[:per],
              key: &Keys.network_sign_ups/2,
              on: :before_transaction}

      validate match(:email, @email_pattern) do
        message "Enter a valid email address."
      end

      # Hashes the provided password
      change AshAuthentication.Strategy.Password.HashPasswordChange

      # Generates an authentication token for the user
      change AshAuthentication.GenerateTokenChange

      # validates that the password matches the confirmation
      validate AshAuthentication.Strategy.Password.PasswordConfirmationValidation

      validate fn changeset, _context ->
        if Ash.Changeset.get_argument(changeset, :legal_acceptance) do
          :ok
        else
          {:error,
           field: :legal_acceptance,
           message:
             "You must accept the Terms of Service and Code of Conduct to create an account."}
        end
      end

      change fn changeset, _context ->
        changeset
        |> Ash.Changeset.change_attribute(:legal_terms_accepted_at, DateTime.utc_now())
        |> Ash.Changeset.change_attribute(
          :legal_documents_version,
          Huddlz.Legal.current_version()
        )
      end

      metadata :token, :string do
        description "A JWT that can be used to authenticate the user."
        allow_nil? false
      end
    end

    action :request_password_reset_token do
      description "Send password reset instructions to a user if they exist."

      argument :email, :ci_string do
        allow_nil? false
      end

      validate match(:email, @email_pattern) do
        message "Enter a valid email address."
      end

      # queues the reset mail; see Huddlz.Accounts.PasswordReset
      run Huddlz.Accounts.User.Actions.RequestPasswordReset
    end

    update :reset_password_with_token do
      # the link is checked again under a row lock, which an atomic update cannot take
      require_atomic? false

      argument :reset_token, :string do
        allow_nil? false
        sensitive? true
      end

      argument :password, :string do
        description "The proposed password for the user, in plain text."
        allow_nil? false
        constraints min_length: 8
        sensitive? true
      end

      argument :password_confirmation, :string do
        description "The proposed password for the user (again), in plain text."
        allow_nil? false
        sensitive? true
      end

      # validates the provided reset token
      validate AshAuthentication.Strategy.Password.ResetTokenValidation

      # ...and again under the account's row lock, where an email change that
      # revoked the link in the meantime is visible
      change get_and_lock(:for_update)
      change Huddlz.Accounts.User.Changes.RevalidateResetLink
      change Huddlz.Accounts.User.Changes.RefuseBarredInbox

      # validates that the password matches the confirmation
      validate AshAuthentication.Strategy.Password.PasswordConfirmationValidation

      # Hashes the provided password
      change AshAuthentication.Strategy.Password.HashPasswordChange

      # Generates an authentication token for the user
      change AshAuthentication.GenerateTokenChange

      # A reset link proves the inbox and confirms the account, like a
      # confirmation link, so waiting email invitations become available.
      change Huddlz.Accounts.User.Changes.QueueConfirmedInvitations
      change Huddlz.Accounts.User.Changes.NotifyPasswordChanged
    end

    read :sign_in_with_api_key do
      argument :api_key, :string, allow_nil?: false, sensitive?: true
      prepare AshAuthentication.Strategy.ApiKey.SignInPreparation
    end
  end

  policies do
    # Authentication strategies may be called from a browser viewing session.
    # Carry its actor through those calls as well as through profile forms.
    bypass AshAuthentication.Checks.AshAuthenticationInteraction do
      forbid_if ImpersonatedActor
      authorize_if always()
    end

    policy [
      ImpersonatedActor,
      action([
        :set_password,
        :change_password,
        :reset_password_with_token,
        :request_password_reset_token,
        :register_with_password,
        :sign_in_with_password,
        :sign_in_with_token,
        :sign_in_with_api_key,
        :log_out_everywhere,
        :delete_account,
        :resend_confirmation,
        :change_email,
        :cancel_email_change,
        :resend_email_change,
        :approve_email_change,
        :report_email_change
      ])
    ] do
      access_type :strict
      forbid_if always()
    end

    # A confirmation link for a different account can still start its own session.
    policy [ImpersonatedActor, action(:confirm)] do
      forbid_if expr(id == ^actor(:id))
      authorize_if AshAuthentication.Checks.AshAuthenticationInteraction
    end

    # Self-role-change is forbidden for everyone, including admins. This
    # regular policy runs before the admin bypass below — and because the
    # bypass excludes :update_role, admins are subject to it. Without this,
    # an admin could demote themselves and lock /admin out; `Ash.can?` would
    # also report self-edits as allowed, so UIs couldn't pre-disable the
    # control.
    policy action(:update_role) do
      description "Admins can change anyone's role except their own"
      forbid_if expr(id == ^actor(:id))
      authorize_if actor_attribute_equals(:role, :admin)
    end

    # Broad admin bypass — applies to everything except the actions refused
    # here, so their own policies hold for admins too: no one changes their
    # own role, suspends themselves or agrees to anything for someone else.
    # Viewing as someone else never counts as being an admin.
    bypass actor_attribute_equals(:role, :admin) do
      forbid_if ImpersonatedActor
      forbid_if action(:update_role)
      forbid_if action([:suspend, :restore])
      forbid_if action(:delete_account)
      forbid_if action([:agree_to_rules_check, :withdraw_rules_check_agreement])
      authorize_if always()
    end

    policy action([:suspend, :restore]) do
      description "Administrators suspend and restore accounts, never their own or another administrator's"
      forbid_if expr(id == ^actor(:id))
      forbid_if expr(role == :admin)
      authorize_if actor_attribute_equals(:role, :admin)
    end

    policy action([
             :read,
             :read_for_others,
             :public_profile,
             :get_by_subject,
             :get_by_email,
             :search
           ]) do
      description """
      Anyone can look a person up. The actions decide what comes back:
      `:read_for_others` neutralizes suspended accounts and `:search`
      finds nobody for someone who is not an administrator.
      """

      authorize_if always()
    end

    policy action(:me) do
      description "Authenticated actors can read themselves"
      authorize_if actor_present()
    end

    policy action(:administrators) do
      forbid_if always()
    end

    policy action([:agree_to_rules_check, :withdraw_rules_check_agreement]) do
      description "Nobody can agree for someone else, including staff looking at huddlz as them"
      forbid_if ImpersonatedActor
      authorize_if expr(id == ^actor(:id))
    end

    policy action(:count_search) do
      authorize_if actor_attribute_equals(:role, :admin)
    end

    policy action(:create) do
      description "Direct creation only for testing/seeding (use authorize?: false)"
      forbid_if always()
    end

    policy action([
             :register_with_password,
             :sign_in_with_password,
             :request_password_reset_token,
             :reset_password_with_token,
             :approve_email_change,
             :report_email_change
           ]) do
      description "Anyone can try; the password or the token sent to an inbox decides"
      authorize_if always()
    end

    policy action([
             :update_display_name,
             :update_home_location,
             :update_notification_preferences,
             :update_push_preferences,
             :choose_times,
             :update_theme_preference,
             :set_password,
             :change_password,
             :change_email,
             :cancel_email_change,
             :resend_email_change,
             :resend_confirmation,
             :record_confirmation_resend,
             :remember_confirmation_destination,
             :delete_account
           ]) do
      description "People change only their own account"
      authorize_if expr(id == ^actor(:id))
    end
  end

  pub_sub do
    module Phoenix.PubSub
    name Huddlz.PubSub
    prefix "user"
    transform fn notification -> {:account_changed, notification.data.id} end

    # Every page a person has open follows their own account.
    publish_all :update, [:id]

    # The admin pages are about everyone.
    publish_all :create, "all"
    publish_all :update, "all"
  end

  changes do
    change Huddlz.Accounts.User.Changes.ForgetPushDevices, on: [:update]
  end

  validations do
    validate {NameRules, attribute: :display_name, refuse: [:contacts, :staff]} do
      where changing(:display_name)
    end

    validate match(:email, @email_pattern) do
      where changing(:email)
      message "Enter a valid email address."
    end
  end

  attributes do
    attribute :confirmation_destination, :string, sensitive?: true

    uuid_primary_key :id

    attribute :email, :ci_string do
      allow_nil? false
      public? true
    end

    attribute :confirmation_resends, {:array, :integer} do
      allow_nil? false
      default []
      sensitive? true
    end

    attribute :email_change_resends, {:array, :integer} do
      allow_nil? false
      default []
      sensitive? true
    end

    attribute :pending_email_change, :map do
      sensitive? true
    end

    attribute :display_name, :string do
      description "Name the user wants others to identify them as"
      allow_nil? false
      public? true
      constraints min_length: 1, max_length: 70
    end

    attribute :role, Huddlz.Accounts.Role do
      description "User's role determines their permissions in the system"
      allow_nil? false
      default :user
    end

    attribute :hashed_password, :string do
      sensitive? true
    end

    attribute :confirmed_at, :utc_datetime_usec do
      # Allow setting for testing/seeding purposes
      public? true
    end

    create_timestamp :inserted_at do
      description "Account creation time, or a historical estimate identified by signup_date_source"
    end

    attribute :signup_date_source, :atom do
      description "Whether the sign-up date was recorded or estimated from confirmation or migration"
      allow_nil? false
      default :recorded
      constraints one_of: [:recorded, :confirmation, :migration]
    end

    attribute :home_location, :string do
      description "User's home city/region for pre-filling location search"
      public? true
      constraints max_length: 200
    end

    attribute :home_latitude, :float do
      constraints min: -90, max: 90
    end

    attribute :home_longitude, :float do
      constraints min: -180, max: 180
    end

    attribute :home_time_zone, :string do
      description "IANA time zone for the user's saved home search location"
      constraints min_length: 1, max_length: 100
    end

    attribute :suspended_at, :utc_datetime_usec do
      description "When an administrator suspended this account; nil once restored"
    end

    attribute :suspension_reason, :string do
      description "Why the account was suspended. Administrators only; never sent to the person."
      constraints max_length: 500
    end

    attribute :deleted_at, :utc_datetime_usec do
      description "When the person deleted their account; the row is kept anonymized"
    end

    attribute :held_inbox, :string do
      description "Fingerprint of a deleted account's inbox, kept while a report or suspension could still need it"
      sensitive? true
    end

    attribute :theme_preference, Huddlz.Accounts.ThemePreference do
      description "Follow the device appearance, or always light or dark"
      allow_nil? false
      default :system
      public? true
    end

    attribute :notification_preferences, :map do
      description "Per-trigger email opt-in/out. Missing keys fall back to the trigger's default."
      allow_nil? false
      default %{}
      public? true
    end

    attribute :push_preferences, :map do
      description "Per-trigger push opt-in/out, on every phone. Missing keys fall back to the trigger's default."
      allow_nil? false
      default %{}
    end

    attribute :coming_up_times, {:array, :integer} do
      description "How many minutes before a huddl in their groups to tell them it's coming up, if they haven't RSVPd"
      allow_nil? false
      default [7 * 24 * 60]
    end

    attribute :reminder_times, {:array, :integer} do
      description "How many minutes before a huddl they're going to to remind them"
      allow_nil? false
      default [24 * 60, 60]
    end

    attribute :rules_check_agreed_at, :utc_datetime_usec do
      description "When the person agreed to have an AI read what they write to others; empty when they haven't, or took it back"
      public? true
    end

    attribute :legal_terms_accepted_at, :utc_datetime_usec do
      description "UTC timestamp of the user's most recent affirmative legal acceptance"
      sensitive? true
    end

    attribute :legal_documents_version, :string do
      description "Version of the Terms, Code of Conduct, and Privacy Policy accepted by the user"
      sensitive? true
    end
  end

  relationships do
    has_many :rsvps, Huddlz.Communities.HuddlAttendee do
      destination_attribute :user_id
    end

    has_many :profile_pictures, Huddlz.Accounts.ProfilePicture do
      destination_attribute :user_id
    end

    has_many :group_invitations, Huddlz.Communities.GroupInvitation do
      destination_attribute :invitee_id
    end

    belongs_to :suspended_by, Huddlz.Accounts.User do
      description "The administrator who suspended this account"
    end

    has_many :valid_api_keys, Huddlz.Accounts.ApiKey do
      filter expr(valid)
    end

    has_many :reports_received, Huddlz.Accounts.AccountReport do
      destination_attribute :reported_user_id
    end
  end

  calculations do
    calculate :suspended, :boolean, expr(not is_nil(suspended_at)) do
      description "True while an administrator's suspension is in force"
    end

    calculate :chat_paused, :boolean, expr(open_reporter_count >= ^@reporters_to_pause) do
      description """
      True while reports from several people wait for huddlz staff. The person's
      chat messages are hidden and they can't write new ones; the rest of the
      account is left alone.
      """
    end

    calculate :is_admin, :boolean, expr(role == :admin) do
      description """
      Single expression for "this user is an admin". Use this — instead of
      a fresh `role == :admin` check — in expressions and code so the rule
      stays in one place if admin semantics ever broaden.
      """
    end
  end

  aggregates do
    count :open_report_count, :reports_received do
      description "Reports about this account that administrators have not yet handled"
      filter expr(is_nil(handled_at) and expires_at > now())
    end

    count :open_reporter_count, :reports_received do
      description "How many different people those reports come from"
      field :reporter_id
      uniq? true
      authorize? false
      filter expr(is_nil(handled_at) and expires_at > now())
    end

    first :current_profile_picture_url, :profile_pictures, :thumbnail_path do
      description "Returns the thumbnail path of the user's current profile picture"
      sort inserted_at: :desc
      filter expr(is_nil(deleted_at))
    end
  end

  identities do
    # Email is required. The predicate keeps the same unique addresses while
    # excluding this index from PostgreSQL's candidate foreign keys. Updating
    # email can then coexist with foreign keys to the immutable account ID.
    identity :unique_email, [:email] do
      where expr(not is_nil(email))
    end
  end

  @doc """
  True when the given user has the `:admin` role. Nil-safe so callers can
  pass `current_user` directly without a separate nil guard.

  Reads the `:is_admin` calculation when it has been loaded; falls back to
  inspecting `:role` directly so callers that haven't loaded the calc
  (e.g. policies handing us a raw actor) still get a correct answer.
  """
  def admin?(%{is_admin: true}), do: true
  def admin?(%{is_admin: false}), do: false
  def admin?(%{role: :admin}), do: true
  def admin?(_), do: false

  @doc "How many people have to report someone to pause their chat until staff decide."
  def reporters_to_pause, do: @reporters_to_pause

  @doc "True once the person has deleted their account. Nil-safe."
  def deleted?(%{deleted_at: %DateTime{}}), do: true
  def deleted?(_), do: false

  @doc "True while the account is suspended. Nil-safe."
  def suspended?(%{suspended_at: %DateTime{}}), do: true
  def suspended?(_), do: false

  @doc "True while the person agrees to have what they write read before it's sent. Nil-safe."
  def agreed_to_rules_check?(%{rules_check_agreed_at: %DateTime{}}), do: true
  def agreed_to_rules_check?(_), do: false
end
