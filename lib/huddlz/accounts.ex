defmodule Huddlz.Accounts do
  @moduledoc """
  The Accounts domain handles user authentication and authorization.
  """

  use Ash.Domain,
    otp_app: :huddlz,
    extensions: [AshJsonApi.Domain, AshPaperTrail.Domain]

  paper_trail do
    include_versions? true
  end

  resources do
    resource Huddlz.Accounts.Token

    resource Huddlz.Accounts.User do
      define :get_user, action: :read, get_by: [:id]
      define :get_user_for_others, action: :read_for_others, get_by: [:id]
      define :count_users, action: :count_search, args: [:query, :suspended]
      define :update_notification_preferences, action: :update_notification_preferences
      define :update_push_preferences, action: :update_push_preferences, args: [:preferences]
      define :choose_times, action: :choose_times
      define :get_current_user, action: :me
      # Define proper code interfaces for actions
      define :search_users, action: :search, args: [:query]
      define :update_role, action: :update_role, args: [:role]
      define :suspend_user, action: :suspend, args: [:reason]
      define :restore_user, action: :restore
      define :delete_account, action: :delete_account, args: [:current_password]
      define :get_by_email, action: :get_by_email, args: [:email]
      define :update_display_name, action: :update_display_name, args: [:display_name]

      define :update_home_location,
        action: :update_home_location,
        args: [:home_location, :home_latitude, :home_longitude, :home_time_zone]

      define :agree_to_rules_check, action: :agree_to_rules_check
      define :withdraw_rules_check_agreement, action: :withdraw_rules_check_agreement
      define :list_administrators, action: :administrators
      define :change_email, action: :change_email, args: [:email, :current_password]
      define :resend_confirmation, action: :resend_confirmation
    end

    resource Huddlz.Accounts.ProfilePicture do
      define :create_profile_picture, action: :create
      define :replace_profile_picture, action: :replace
      define :get_current_profile_picture, action: :get_current_for_user, args: [:user_id]
      define :list_profile_pictures, action: :list_for_user, args: [:user_id]
      define :delete_profile_picture, action: :destroy
      define :soft_delete_profile_picture, action: :soft_delete
    end

    resource Huddlz.Accounts.ApiKey

    resource Huddlz.Accounts.UsageMeasurement

    resource Huddlz.Accounts.ActiveDay do
      define :record_active_day, action: :record
    end

    resource Huddlz.Accounts.Sticker do
      define :award_sticker, action: :award
      define :list_stickers, action: :read
    end

    resource Huddlz.Accounts.Profile do
      define :get_profile, action: :get
    end

    resource Huddlz.Accounts.AccountReport do
      define :report_account, action: :report
      define :get_account_report, action: :read, get_by: [:id]
      define :count_account_reports, action: :count_queue, args: [:handled]
      define :list_account_reports, action: :queue, args: [{:optional, :handled}]
      define :hold_words, action: :hold_words
      define :words_still_held, action: :still_held, args: [:reported_user_id, :held_words]
      define :mark_report_handled, action: :mark_handled
      define :reopen_report, action: :reopen
    end

    resource Huddlz.Accounts.OutsideFeedback do
      define :give_outside_feedback, action: :give, args: [:likes, {:optional, :words}]
      define :get_outside_feedback, action: :read, get_by: [:user_id], not_found_error?: false
      define :list_outside_feedback, action: :read
    end

    resource Huddlz.Accounts.UserBlock do
      define :block_huddl_organizer, action: :block_organizer, args: [:huddl_id]
      define :block_group_owner, action: :block_group_owner, args: [:group_id]
    end
  end
end
