defmodule Huddlz.Communities do
  @moduledoc """
  The Communities domain manages groups, huddlz, and group memberships.
  """

  use Ash.Domain,
    otp_app: :huddlz,
    extensions: [AshJsonApi.Domain, AshGraphql.Domain, AshPaperTrail.Domain]

  paper_trail do
    include_versions? true
  end

  resources do
    resource Huddlz.Communities.Huddl do
      define :get_huddl, action: :read, get_by: [:id]
      define :get_copy_source, action: :copy_source, args: [:id], not_found_error?: false
      define :create_huddl, action: :create

      define :location_deletion_blockers,
        action: :location_deletion_blockers,
        args: [:group_id, :group_location_id]

      define :search_huddlz,
        action: :search,
        args: [
          :query,
          {:optional, :date_filter},
          {:optional, :event_type},
          {:optional, :search_latitude},
          {:optional, :search_longitude},
          {:optional, :distance_miles},
          {:optional, :relationship}
        ],
        get?: false

      define :get_group_huddlz, action: :by_group, args: [:group_id]
      define :get_past_group_huddlz, action: :past_by_group, args: [:group_id]

      define :group_calendar,
        action: :group_calendar,
        args: [:group_id, :first_day, :last_day]

      define :huddlz_for_organizer,
        action: :huddlz_for_organizer,
        args: [{:optional, :state}],
        get?: false

      define :count_organizer_huddlz, action: :count_for_organizer, args: [:group_id, :state]
      define :latest_uncounted_huddl, action: :latest_uncounted_for_group, args: [:group_id]

      define :update_huddl, action: :update
      define :rsvp_huddl, action: :rsvp
      define :cancel_rsvp_huddl, action: :cancel_rsvp
      define :join_waitlist_huddl, action: :join_waitlist
      define :leave_waitlist_huddl, action: :leave_waitlist
      define :publish_huddl, action: :publish
      define :cancel_huddl, action: :cancel, args: [{:optional, :cancellation_reason}]
      define :suggest_joining, action: :suggest_joining
      define :huddlz_due_for_join_suggestions, action: :due_for_join_suggestions

      define :get_huddl_still_worth_reminding,
        action: :still_worth_reminding,
        args: [:id, :user_id, :starts_at, :going],
        not_found_error?: false

      define :get_huddl_still_on, action: :still_on, args: [:id], not_found_error?: false

      define :get_huddl_timely_for_join_suggestion,
        action: :timely_for_join_suggestion,
        args: [:id],
        not_found_error?: false

      define :record_turnout, action: :record_turnout
      define :skip_turnout, action: :skip_turnout
      define :destroy_huddl, action: :destroy
    end

    resource Huddlz.Communities.Group do
      define :create_group,
        action: :create_group,
        args: [:name, :description, :location, :time_zone, :is_public]

      define :search_groups, action: :search, args: [{:optional, :search}]

      define :groups_worth_watching,
        action: :worth_watching,
        args: [:search_latitude, :search_longitude]

      define :get_by_owner, action: :get_by_owner
      define :get_organizable_groups, action: :get_organizable
      define :get_joined_groups, action: :get_joined
      define :groups_for_actor, action: :groups_for_actor, args: [{:optional, :relationship}]
      define :drop_in?, action: :drop_in?, args: [:group_id]
      define :list_drop_ins, action: :drop_ins
      define :get_by_slug, action: :get_by_slug, args: [:slug]
      define :get_group_for_organize, action: :get_for_organize, get_by: [:slug]
      define :get_group_for_organize_by_id, action: :get_for_organize, get_by: [:id]
      define :group_overview, action: :overview, args: [:group_id, {:optional, :period}]

      define :transfer_group_ownership,
        action: :transfer_ownership,
        args: [:new_owner_id]

      define :destroy_group, action: :destroy
      define :archive_group, action: :archive
      define :restore_group, action: :unarchive
      define :archived_groups, action: :archived
      define :get_visible_group, action: :read_with_archived, get_by: [:id]
      define :get_visible_group_by_slug, action: :get_visible_by_slug, args: [:slug]
    end

    resource Huddlz.Communities.GroupImage do
      define :create_group_image, action: :create
      define :create_pending_group_image, action: :create_pending
      define :assign_group_image_to_group, action: :assign_to_group, args: [:group_id]
      define :get_current_group_image, action: :get_current_for_group, args: [:group_id]
      define :list_group_images, action: :list_for_group, args: [:group_id]
      define :soft_delete_group_image, action: :soft_delete
    end

    resource Huddlz.Communities.HuddlCoverImage do
      define :create_huddl_cover_image, action: :create
      define :create_pending_huddl_cover_image, action: :create_pending, args: [:group_id]
      define :assign_huddl_cover_image_to_huddl, action: :assign_to_huddl, args: [:huddl_id]
      define :get_huddl_cover_image_by_id, action: :read, get_by: [:id]
      define :get_current_huddl_cover_image, action: :get_current_for_huddl, args: [:huddl_id]
      define :list_huddl_cover_images, action: :list_for_huddl, args: [:huddl_id]
      define :soft_delete_huddl_cover_image, action: :soft_delete
    end

    resource Huddlz.Communities.HuddlPhoto do
      define :create_huddl_photo, action: :create
      define :get_huddl_photo_by_id, action: :read, get_by: [:id]
      define :list_huddl_photos, action: :list_for_huddl, args: [:huddl_id]
      define :destroy_huddl_photo, action: :destroy
    end

    resource Huddlz.Communities.HuddlUpdate do
      define :send_huddl_update, action: :send, args: [:huddl_id, :body]
      define :list_huddl_updates, action: :for_huddl, args: [:huddl_id]
      define :remove_huddl_update, action: :remove
    end

    resource Huddlz.Communities.HuddlMessage do
      define :send_huddl_message, action: :send, args: [:huddl_id, :body]
      define :get_huddl_message, action: :read, get_by: [:id]
      define :list_huddl_messages, action: :for_huddl, args: [:huddl_id]
      define :remove_huddl_message, action: :remove
    end

    resource Huddlz.Communities.HuddlMessageReport do
      define :report_huddl_message, action: :report, args: [:message_id, :reason]
    end

    resource Huddlz.Communities.GroupMember do
      define :join_group, action: :join_group, args: [:group_id]
      define :leave_group, action: :leave_group
      define :add_member, action: :add_member, args: [:group_id, :user_id, :role]
      define :get_group_member, action: :read, get_by: [:group_id, :user_id]

      define :accept_invitation_membership,
        action: :accept_invitation,
        args: [:group_id, :user_id, :role]

      define :set_member_role, action: :set_role, args: [:role]
      define :remove_member, action: :remove_member, args: [:group_id, :user_id]
      define :change_member_role, action: :change_role, args: [:role]
      define :get_by_group, action: :get_by_group, args: [:group_id]
      define :get_membership_in_group, action: :get_in_group, args: [:group_id], get?: true
    end

    resource Huddlz.Communities.DropInReminder do
      define :dismiss_join_suggestion, action: :dismiss, args: [:group_id]
      define :close_drop_in_reminder, action: :close
      define :mark_join_suggestion_emailed, action: :mark_emailed
      define :release_join_suggestion, action: :release_claim
      define :get_drop_in_reminder, action: :for_group, args: [:group_id], get?: true
    end

    resource Huddlz.Communities.GroupWatch do
      define :watch_group, action: :watch, args: [:group_id]
      define :unwatch_group, action: :destroy
      define :get_group_watch, action: :read, get_by: [:group_id]
      define :list_group_watches, action: :current
    end

    resource Huddlz.Communities.WatchDay do
      define :record_watch_day, action: :record, args: [:day]
    end

    resource Huddlz.Communities.GroupInvitation do
      define :invite_to_group,
        action: :invite,
        args: [:group_id, :invitee_id, {:optional, :role}]

      define :invite_to_group_by_email,
        action: :invite,
        args: [:group_id, :email, {:optional, :role}]

      define :open_email_group_invitation, action: :open_email_invitation, args: [:token]
      define :deliver_group_invitation_to_account, action: :deliver_to_account
      define :group_invitations_for_actor, action: :mine
      define :get_group_invitation, action: :read, get_by: [:id]
      define :get_group_invitation_for_actor, action: :get_mine, args: [:id], get?: true
      define :list_group_invitations, action: :for_group, args: [:group_id]
      define :accept_group_invitation, action: :accept
      define :decline_group_invitation, action: :decline
      define :revoke_group_invitation, action: :revoke
      define :expire_group_invitation, action: :expire
      define :list_pending_group_invitations_for_user, action: :pending_for_user
      define :count_pending_group_invitations_for_user, action: :count_pending_for_user
    end

    resource Huddlz.Communities.HuddlAttendee do
      define :check_user_rsvp, action: :check_rsvp, args: [:huddl_id]
      define :list_huddl_attendees, action: :by_huddl, args: [:huddl_id], get?: false
      define :list_huddl_waitlist, action: :waitlist_for_huddl, args: [:huddl_id], get?: false

      define :list_drop_in_spots, action: :drop_in_spots, args: [:group_ids], get?: false

      define :list_huddl_notification_recipients,
        action: :notification_recipients,
        args: [:huddl_ids],
        get?: false
    end

    resource Huddlz.Communities.GroupActivity do
      define :list_group_activity, action: :for_group, args: [:group_id, {:optional, :limit}]
    end

    resource Huddlz.Communities.HuddlTemplate

    resource Huddlz.Communities.SocialConnection do
      define :connect_place, action: :connect, args: [:group_id]
      define :list_social_connections, action: :for_group, args: [:group_id]
      define :get_social_connection, action: :read, get_by: [:id]
      define :reconnect_social_connection, action: :reconnect
      define :edit_social_connection, action: :edit
      define :pause_social_connection, action: :pause
      define :resume_social_connection, action: :resume
      define :remove_social_connection, action: :remove
      define :mark_social_connection_needs_reconnecting, action: :mark_needs_reconnecting
      define :send_social_test_post, action: :send_test_post, args: [:id]
    end

    resource Huddlz.Communities.SocialPost do
      define :list_upcoming_social_posts, action: :upcoming_for_group, args: [:group_id]
      define :list_recent_social_posts, action: :recent_for_group, args: [:group_id]
    end

    resource Huddlz.Communities.GroupLocation do
      define :list_group_locations, action: :by_group, args: [:group_id]
      define :get_group_location, action: :read, get_by: [:id]
      define :destroy_group_location, action: :destroy
    end
  end

  @doc """
  Deletes a saved location and distinguishes an already-completed deletion
  from a failed deletion.

  Concurrent callers can safely treat `{:ok, :already_deleted}` as success.
  """
  def delete_group_location(location, opts \\ []) do
    with {:error, error} <- destroy_group_location(location, opts) do
      case get_group_location(location.id, authorize?: false, not_found_error?: false) do
        {:ok, nil} -> {:ok, :already_deleted}
        _still_there_or_unknown -> {:error, error}
      end
    end
  end

  @invitation_details [:group, :invitee, :inviter, :invitee_confirmed?]

  @doc """
  Loads the private invitation details after an invitation action has already
  authorized access to the invitation itself.
  """
  def load_group_invitation_details(invitation),
    do: Ash.load(invitation, @invitation_details, authorize?: false)

  def load_group_invitation_details!(invitation),
    do: Ash.load!(invitation, @invitation_details, authorize?: false)
end
