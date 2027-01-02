defmodule Huddlz.Communities.Huddl do
  @moduledoc """
  A huddl is a gathering within the huddlz platform.
  """

  alias Huddlz.Communities
  alias Huddlz.Communities.{Group, ReleaseSpots}
  alias Huddlz.NameRules

  require Ash.Query

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Communities,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    notifiers: [Ash.Notifier.PubSub],
    extensions: [AshOban, AshJsonApi.Resource, AshGraphql.Resource],
    fragments: [Huddlz.Audit.Trail, Huddlz.Accounts.ConfirmedWrites],
    primary_read_warning?: false

  @doc "Whether the viewer can open the edit form for a huddl with its group loaded."
  def editable_by?(huddl, actor) do
    Group.active?(huddl.group) and Communities.can_update_huddl?(actor, huddl)
  end

  @doc "Whether the huddl is a draft that has not ended."
  def publishable?(huddl),
    do: draft?(huddl) and DateTime.after?(huddl.ends_at, DateTime.utc_now())

  @doc "Whether cancellation would transition this huddl to cancelled."
  def cancellable?(%{published_at: %DateTime{}, cancelled_at: nil, ends_at: ends_at}),
    do: DateTime.after?(ends_at, DateTime.utc_now())

  def cancellable?(_huddl), do: false

  @doc "Whether the huddl was ever published. A cancelled huddl still was."
  def published?(%{published_at: published_at}), do: not is_nil(published_at)

  @doc "Whether the huddl was called off."
  def cancelled?(%{cancelled_at: cancelled_at}), do: not is_nil(cancelled_at)

  @doc "Whether the huddl is still a draft: saved, never published."
  def draft?(huddl), do: not published?(huddl)

  graphql do
    type :huddl

    # A viewer may retain access to a cancelled huddl after leaving its private group.
    nullable_fields [:group]

    queries do
      get :get_huddl, :read
      list :search_huddlz, :search
      list :upcoming_huddlz, :upcoming
      list :past_huddlz, :past
      list :huddlz_in_group, :by_group
    end

    mutations do
      create :create_huddl, :create
      update :update_huddl, :update
      update :publish_huddl, :publish
      update :cancel_huddl, :cancel
      update :rsvp_to_huddl, :rsvp
      update :join_huddl_waitlist, :join_waitlist
      update :cancel_rsvp_to_huddl, :cancel_rsvp
      update :record_huddl_turnout, :record_turnout
      update :skip_huddl_turnout, :skip_turnout
      destroy :delete_huddl, :destroy
    end
  end

  json_api do
    type "huddl"
    includes [:group]

    default_fields [
      :id,
      :title,
      :description,
      :starts_at,
      :ends_at,
      :time_zone,
      :event_type,
      :physical_location,
      :is_private,
      :thumbnail_url,
      :max_attendees,
      :at_capacity,
      :going_count,
      :spots_left,
      :attendance_state,
      :organized_by_me,
      :published_at,
      :cancelled_at,
      :status,
      :cancellation_reason,
      :inserted_at,
      :image_url,
      :turnout_in_room,
      :turnout_on_call,
      :turnout_recorded_at,
      :turnout_total,
      :show_rate
    ]

    routes do
      base "/huddlz"

      get :read
      index :search
      index :upcoming, route: "/upcoming"
      index :past, route: "/past"
      index :by_group, route: "/by_group"
      post :create
      patch :update
      patch :publish, route: "/:id/publish"
      patch :cancel, route: "/:id/cancel"
      patch :rsvp, route: "/:id/rsvp"
      patch :join_waitlist, route: "/:id/join_waitlist"
      patch :cancel_rsvp, route: "/:id/cancel_rsvp"
      patch :record_turnout, route: "/:id/record_turnout"
      patch :skip_turnout, route: "/:id/skip_turnout"
      delete :destroy
    end
  end

  field_policies do
    private_fields :include

    # Background jobs act for nobody, so no rule below would let them read a
    # restricted field, and an audit snapshot cannot be built from a record
    # with fields missing. They read the whole huddl.
    field_policy_bypass :* do
      authorize_if AshOban.Checks.AshObanInteraction
    end

    field_policy [:description, :physical_location] do
      authorize_if expr(has_readable_group)
    end

    field_policy :virtual_link do
      authorize_if expr(can_read_virtual_link)
    end

    field_policy :cancellation_reason do
      authorize_if expr(viewer_organizes_group or exists(attendees, user_id == ^actor(:id)))
    end

    # Turnout is organizer planning data; members and the public never see it.
    field_policy [
      :turnout_in_room,
      :turnout_on_call,
      :turnout_recorded_at,
      :turnout_skipped_at,
      :turnout_total,
      :show_rate
    ] do
      authorize_if expr(viewer_organizes_group)
    end

    field_policy :* do
      authorize_if always()
    end
  end

  postgres do
    table "huddlz"
    repo Huddlz.Repo

    references do
      reference :group, on_delete: :delete
      reference :group_location, on_delete: :nilify
      reference :huddl_template, on_delete: :nilify
      reference :published_by, on_delete: :nilify
      reference :cancelled_by, on_delete: :nilify
    end

    custom_indexes do
      index [:ends_at],
        name: "huddlz_held_ends_at_index",
        where: "published_at IS NOT NULL AND cancelled_at IS NULL"

      index "ST_MakePoint(longitude, latitude)",
        name: "huddlz_location_gist_index",
        using: "GIST",
        where: "latitude IS NOT NULL AND longitude IS NOT NULL"
    end
  end

  oban do
    triggers do
      trigger :send_reminders do
        action :send_reminders
        read_action :due_for_reminders
        scheduler_cron "*/2 * * * *"
        queue :notifications
        worker_module_name Huddlz.Notifications.Workers.HuddlReminders
        scheduler_module_name Huddlz.Notifications.Workers.HuddlRemindersScheduler
      end

      trigger :suggest_joining do
        action :suggest_joining
        read_action :due_for_join_suggestions
        scheduler_cron "*/10 * * * *"
        queue :notifications
        worker_module_name Huddlz.Notifications.Workers.SuggestJoining
        scheduler_module_name Huddlz.Notifications.Workers.SuggestJoiningScheduler
      end
    end
  end

  paper_trail do
    # Delivery stamps are bookkeeping, not history.
    ignore_actions [:send_reminders, :suggest_joining]
    ignore_attributes [:inserted_at, :updated_at, :virtual_link, :thumbnail_url]
    metadata :copied_from_id, :uuid
    metadata :copied_source_ends_at, :utc_datetime_usec
  end

  actions do
    destroy :destroy do
      change Huddlz.Communities.Changes.RequireActiveGroup
      primary? true
      require_atomic? false
    end

    destroy :destroy_for_account_deletion do
      description "System-only: remove unpublished drafts when a group owner deletes their account, including in already-archived groups."
      require_atomic? false
    end

    read :read do
      primary? true
      prepare Huddlz.Communities.Huddl.Preparations.FilterByVisibility
    end

    read :copy_source do
      description """
      Fetch a single huddl the actor may copy: a confirmed owner or organizer
      of its active group. Evaluates role, email confirmation, group status,
      and field access, and names the current cover, in one database snapshot
      so none can interleave.
      """

      get? true
      argument :id, :uuid, allow_nil?: false

      prepare build(load: [:current_cover_image_id])

      filter expr(
               id == ^arg(:id) and
                 is_nil(group.archived_at) and
                 ((group.owner_id == ^actor(:id) and not is_nil(group.owner.confirmed_at)) or
                    exists(
                      group.group_members,
                      user_id == ^actor(:id) and role == :organizer and
                        not is_nil(user.confirmed_at)
                    ))
             )
    end

    create :create do
      # Copying fills the group and schedule inputs, so it runs first.
      change Huddlz.Communities.Huddl.Changes.CopyFromHuddl
      change Huddlz.Communities.Changes.RequireActiveGroup
      primary? true

      # A copy fills these from its source, so callers may leave them out.
      # The title is checked here rather than at the end of the action so a
      # blank one is reported alongside the form's other errors.
      allow_nil_input [:title, :group_id, :starts_at, :ends_at]
      validate present(:title), message: "is required"

      accept [
        :title,
        :description,
        :starts_at,
        :ends_at,
        :event_type,
        :virtual_link,
        :is_private,
        :thumbnail_url,
        :max_attendees,
        :group_id,
        :group_location_id
      ]

      argument :draft, :boolean do
        default false
        description "Save the huddl as a draft instead of publishing it."
      end

      # Virtual arguments for form inputs
      argument :date, :date, allow_nil?: true
      argument :start_time, :time, allow_nil?: true

      argument :duration_minutes, :integer do
        constraints min: 15, max: 1440
      end

      argument :is_recurring, :boolean, default: false
      argument :repeat_until, :date, allow_nil?: true
      argument :frequency, :string, allow_nil?: true

      argument :pending_image_id, :uuid, allow_nil?: true, public?: false

      # Which series a huddl belongs to is never a caller's choice. The series
      # code names it here for the dates it generates; AddHuddlTemplate starts
      # a new one.
      argument :series_template_id, :uuid, allow_nil?: true, public?: false

      argument :copied_from_id, :uuid do
        description "Another huddl of the same group to copy. Details you leave out come from it; the date is always yours."
      end

      argument :copy_cover, :boolean do
        default true

        description "When copying, whether the copy gets its own copy of the source's cover image."
      end

      validate present(:frequency) do
        where argument_equals(:is_recurring, true)
        message "is required for recurring huddlz"
      end

      validate present(:repeat_until) do
        where argument_equals(:is_recurring, true)
        message "is required for recurring huddlz"
      end

      validate Huddlz.Communities.Huddl.Validations.SeriesTemplateMatchesGroup
      change set_attribute(:huddl_template_id, arg(:series_template_id), set_when_nil?: false)
      change Huddlz.Communities.Huddl.Changes.SetCreatorToActor

      # Starting a series reserves the creator's spot on the first date.
      # Later dates inherit authorship. Everyone RSVPs for themselves.
      change Huddlz.Communities.Huddl.Changes.AddCreatorAsAttendee do
        where argument_equals(:series_template_id, nil)
      end

      change Huddlz.Communities.Huddl.Changes.DefaultTimeZoneFromGroup
      change Huddlz.Communities.Huddl.Changes.ApplySavedLocation
      change Huddlz.Communities.Huddl.Changes.CalculateDateTimeFromInputs
      validate Huddlz.Communities.Huddl.Validations.FutureStart

      validate Huddlz.Communities.Huddl.Validations.RecurrenceBoundary do
        where argument_equals(:is_recurring, true)
        only_when_valid? true
      end

      change Huddlz.Communities.Huddl.Changes.ForcePrivateForPrivateGroups
      change Huddlz.Communities.Huddl.Changes.AssignPendingImage
      change Huddlz.Communities.Huddl.Changes.AddHuddlTemplate
      change Huddlz.Communities.Huddl.Changes.ClearUnusedLocationFields
      change Huddlz.Communities.Huddl.Changes.DefaultLocationFromGroup

      change set_attribute(:published_at, &DateTime.utc_now/0),
        where: negate(argument_equals(:draft, true))

      change set_attribute(:published_by_id, actor(:id)),
        where: negate(argument_equals(:draft, true))

      change Huddlz.Communities.Huddl.Changes.NotifyNewInGroup
      change Huddlz.Communities.Huddl.Changes.PlanSocialPosts
      validate Huddlz.TimeZone.Validation
      validate {Huddlz.Communities.Huddl.Validations.WebUrlValidation, attribute: :virtual_link}
    end

    update :publish do
      change Huddlz.Communities.Changes.RequireActiveGroup

      description "Publish a draft huddl. Repeated publication is a no-op. Refused while the dates of its new series are still being added."

      require_atomic? false

      argument :whole_series, :boolean do
        default false

        description "Publish every draft date of the huddl's series that has not ended, not just this one."
      end

      change Huddlz.Communities.Huddl.Changes.HoldSeriesInOrder

      validate Huddlz.Communities.Huddl.Validations.EveryDateAdded do
        where attribute_equals(:published_at, nil)
        before_action? true
      end

      change {Huddlz.Communities.Huddl.Changes.TransitionLifecycle, to: :published}

      change Huddlz.Communities.Huddl.Changes.PublishSeries do
        where argument_equals(:whole_series, true)
      end

      change Huddlz.Communities.Huddl.Changes.NotifyNewInGroup
      change Huddlz.Communities.Huddl.Changes.PlanSocialPosts
    end

    update :cancel do
      change Huddlz.Communities.Changes.RequireActiveGroup
      description "Cancel a published huddl without deleting its details or RSVP history."
      require_atomic? false

      argument :cancellation_reason, :string do
        constraints allow_empty?: true, max_length: 1000
      end

      change {Huddlz.Communities.Huddl.Changes.TransitionLifecycle, to: :cancelled}
      change Huddlz.Communities.Huddl.Changes.NotifyCancelled
      change Huddlz.Communities.Huddl.Changes.PlanSocialPosts
    end

    update :record_turnout do
      change Huddlz.Communities.Changes.RequireActiveGroup

      description "Record how many people came, once the huddl has ended: the room, the call, or both by huddl type."

      require_atomic? false

      argument :in_room, :integer do
        constraints min: 0
      end

      argument :on_call, :integer do
        constraints min: 0
      end

      change Huddlz.Communities.Huddl.Changes.RecordTurnout
    end

    update :skip_turnout do
      change Huddlz.Communities.Changes.RequireActiveGroup
      require_atomic? false

      description "Dismiss the turnout prompt for this huddl. Turnout can still be recorded later."

      change set_attribute(:turnout_skipped_at, &DateTime.utc_now/0)
    end

    update :update do
      change Huddlz.Communities.Changes.RequireActiveGroup
      change Huddlz.Communities.Huddl.Changes.HoldSeriesInOrder
      primary? true

      accept [
        :title,
        :description,
        :starts_at,
        :ends_at,
        :event_type,
        :virtual_link,
        :is_private,
        :thumbnail_url,
        :max_attendees,
        :group_location_id
      ]

      argument :pending_image_id, :uuid, public?: false
      change Huddlz.Communities.Changes.ReplaceCover

      # Virtual arguments for form inputs
      argument :date, :date, allow_nil?: true
      argument :start_time, :time, allow_nil?: true

      argument :duration_minutes, :integer do
        constraints min: 15, max: 1440
      end

      argument :repeat_until, :date
      argument :frequency, :string

      argument :edit_type, :string do
        constraints allow_empty?: true
        default "instance"
      end

      argument :suppress_update_notification, :boolean do
        allow_nil? false
        default false
        public? false
      end

      require_atomic? false

      change fn changeset, _context ->
        if Ash.load!(changeset.data, :in_series, authorize?: false).in_series do
          changeset
        else
          Ash.Changeset.set_argument(changeset, :edit_type, "instance")
        end
      end do
        where argument_equals(:edit_type, "all")
      end

      validate present(:frequency) do
        where argument_equals(:edit_type, "all")
        message "is required when editing the whole series"
      end

      validate present(:repeat_until) do
        where argument_equals(:edit_type, "all")
        message "is required when editing the whole series"
      end

      change Huddlz.Communities.Huddl.Changes.DefaultTimeZoneFromGroup
      change Huddlz.Communities.Huddl.Changes.ApplySavedLocation
      change Huddlz.Communities.Huddl.Changes.CalculateDateTimeFromInputs

      validate Huddlz.Communities.Huddl.Validations.RecurrenceBoundary do
        where argument_equals(:edit_type, "all")
        only_when_valid? true
      end

      change Huddlz.Communities.Huddl.Changes.ForcePrivateForPrivateGroups
      change Huddlz.Communities.Huddl.Changes.ClearUnusedLocationFields

      change before_action(&ReleaseSpots.when_huddl_becomes_private/2) do
        where [changing(:is_private), attribute_equals(:is_private, true)]
      end

      change Huddlz.Communities.Huddl.Changes.EditRecurringHuddlz
      change Huddlz.Communities.Huddl.Changes.DefaultLocationFromGroup
      change Huddlz.Communities.Huddl.Changes.EnforceCapacityFloor
      change Huddlz.Communities.Huddl.Changes.TrackScheduleHistory
      change set_attribute(:reminded_at, &DateTime.utc_now/0), where: changing(:starts_at)
      change Huddlz.Communities.Huddl.Changes.NotifyMeaningfulUpdate
      change Huddlz.Communities.Huddl.Changes.PromoteOnCapacityIncrease
      change Huddlz.Communities.Huddl.Changes.PlanSocialPosts
      validate Huddlz.TimeZone.Validation
      validate {Huddlz.Communities.Huddl.Validations.WebUrlValidation, attribute: :virtual_link}
    end

    read :read_for_group_lifecycle do
      description "Internal parent lookup for serializing changes with archival."
    end

    read :archive_blockers do
      description "Internal lifecycle check for group archival."
      filter expr(live)
    end

    read :location_deletion_blockers do
      description "Internal integrity check including private huddlz and drafts."
      argument :group_id, :uuid, allow_nil?: false
      argument :group_location_id, :uuid, allow_nil?: false

      filter expr(
               group_id == ^arg(:group_id) and
                 group_location_id == ^arg(:group_location_id) and ends_at >= now()
             )

      prepare build(select: [:id])
    end

    read :upcoming do
      filter expr(live)
      prepare Huddlz.Communities.Huddl.Preparations.FilterByVisibility
      prepare Huddlz.Communities.Huddl.Preparations.HideBlockedOrganizers
      prepare build(sort: [starts_at: :asc])
    end

    read :past do
      filter expr(ended)

      prepare Huddlz.Communities.Huddl.Preparations.FilterByVisibility
      prepare build(sort: [starts_at: :desc])
    end

    read :search do
      description "Discover huddlz matching the supplied filters. Defaults to start time ascending unless an explicit field sort is supplied."

      argument :query, :ci_string do
        description "Words in the title, description, group name or place."
      end

      argument :date_filter, :atom do
        allow_nil? false
        default :upcoming

        description "Which days to look at. The ones from today to this_month need search_time_zone and leave out huddlz that have ended; this_weekend is Saturday and Sunday."

        constraints one_of: [
                      :upcoming,
                      :today,
                      :tomorrow,
                      :this_weekend,
                      :this_week,
                      :this_month,
                      :past,
                      :all
                    ]
      end

      argument :event_type, :atom do
        constraints one_of: [:in_person, :virtual, :hybrid]
      end

      argument :search_latitude, :float, allow_nil?: true
      argument :search_longitude, :float, allow_nil?: true

      argument :distance_miles, :integer do
        description "How far in-person and hybrid huddlz may be from the place searched. Send null for any distance."
        default 25
        constraints min: 5, max: 100
      end

      argument :relationship, :atom do
        description """
        Restrict results to huddlz the actor hosts (creator), is attending
        (confirmed RSVP), is on the waitlist for, or that belong to a group
        the actor owns or has joined (:member). :attending excludes
        waitlisted rows; use :waitlisted to find those instead.
        """

        constraints one_of: [:hosting, :attending, :waitlisted, :member]
      end

      argument :search_time_zone, :string do
        description "IANA time zone used for relative calendar date filters"
        constraints min_length: 1, max_length: 100
      end

      argument :now, :utc_datetime, public?: false

      pagination keyset?: true,
                 offset?: true,
                 countable: true,
                 required?: false,
                 default_limit: 20

      prepare Huddlz.Communities.Huddl.Preparations.FilterByVisibility
      prepare Huddlz.Communities.Huddl.Preparations.ApplySearchFilters
      prepare Huddlz.Communities.Huddl.Preparations.HideBlockedOrganizers
    end

    read :by_group do
      description "A group's huddlz that have not ended yet, soonest first."

      argument :group_id, :uuid do
        allow_nil? false
      end

      filter expr(live and group_id == ^arg(:group_id))

      pagination keyset?: true,
                 offset?: true,
                 countable: true,
                 required?: false,
                 default_limit: 10

      prepare Huddlz.Communities.Huddl.Preparations.FilterByVisibility
      prepare Huddlz.Communities.Huddl.Preparations.HideBlockedOrganizers
      prepare build(sort: [starts_at: :asc])
    end

    read :past_by_group do
      argument :group_id, :uuid do
        allow_nil? false
      end

      filter expr(
               group_id == ^arg(:group_id) and
                 ((cancelled and not is_nil(group.archived_at)) or ended)
             )

      pagination keyset?: true,
                 offset?: true,
                 countable: true,
                 required?: false,
                 default_limit: 10

      prepare Huddlz.Communities.Huddl.Preparations.FilterByVisibility
      prepare build(sort: [starts_at: :desc])
    end

    read :group_calendar do
      description "A group's published huddlz, over or not, that start between two days on the clock of where they happen."

      argument :group_id, :uuid, allow_nil?: false
      argument :first_day, :date, allow_nil?: false
      argument :last_day, :date, allow_nil?: false

      filter expr(published and not cancelled and group_id == ^arg(:group_id))

      filter expr(
               fragment(
                 "timezone(?, timezone('UTC', ?))::date BETWEEN ? AND ?",
                 time_zone,
                 starts_at,
                 ^arg(:first_day),
                 ^arg(:last_day)
               )
             )

      prepare Huddlz.Communities.Huddl.Preparations.FilterByVisibility
      prepare Huddlz.Communities.Huddl.Preparations.HideBlockedOrganizers
      prepare build(sort: [starts_at: :asc])
    end

    read :siblings_in_series do
      description """
      Every later instance in the same recurring series, used internally when
      regenerating a series ("edit all"). Deliberately omits the
      FilterByVisibility preparation: series regeneration must find every
      instance, including future private occurrences. Invoke only with
      `authorize?: false` after authorizing the series edit.

      A series belongs to one group, so the read is held to the group of the
      huddl being edited and to huddlz that are in that series: whatever id
      the edited huddl's row names, the read never reaches another group's
      huddlz, nor a one-off whose row names the same series.
      """

      argument :huddl_template_id, :uuid, allow_nil?: false
      argument :group_id, :uuid, allow_nil?: false
      argument :starting_after, :utc_datetime, allow_nil?: false

      filter expr(
               huddl_template_id == ^arg(:huddl_template_id) and
                 group_id == ^arg(:group_id) and
                 in_series and
                 starts_at > ^arg(:starting_after)
             )
    end

    read :get_for_recurrence do
      description """
      Internal, visibility-free fetch of a single huddl by id for the
      recurring-series worker, which runs with no actor. Skips
      FilterByVisibility so a private series can still be regenerated. Invoke
      only with `authorize?: false`.
      """

      get? true
      argument :id, :uuid, allow_nil?: false
      filter expr(id == ^arg(:id))
    end

    read :get_for_mutation do
      description """
      Internal, visibility-free fetch of a single huddl by id for trusted
      attendance and capacity changes that must lock the current database row.
      Deliberately omits FilterByVisibility; invoke only with
      `authorize?: false`.
      """

      get? true
      argument :id, :uuid, allow_nil?: false
      filter expr(id == ^arg(:id))
    end

    read :get_for_lifecycle_transition do
      description """
      Internal visibility-free fetch used while a lifecycle transition holds a
      row lock. Invoke only with `authorize?: false`.
      """

      get? true
      argument :id, :uuid, allow_nil?: false
      filter expr(id == ^arg(:id))
    end

    read :huddlz_for_organizer do
      description """
      Huddlz across every group the actor owns or organizes.

      Note: this is intentionally broader than `Group.get_by_owner` (owner-only).
      The Workspace Groups + Members tabs still scope to owned groups; if those
      surfaces should ever match this action's reach, parallel them with a new
      `groups_for_organizer` action rather than widening `get_by_owner`.
      """

      argument :state, :atom do
        allow_nil? false
        default :published
        constraints one_of: [:live, :draft, :published, :cancelled, :past]
      end

      prepare Huddlz.Communities.Huddl.Preparations.FilterByVisibility

      # Names the actor directly, so a read without one is refused, not empty.
      filter expr(
               group.owner_id == ^actor(:id) or
                 exists(group.group_members, user_id == ^actor(:id) and role == :organizer)
             )

      filter expr(
               (^arg(:state) in [:live, :published] and live) or
                 (^arg(:state) == :draft and not published) or
                 (^arg(:state) == :cancelled and cancelled) or
                 (^arg(:state) == :past and ended)
             )
    end

    action :count_for_organizer, :integer do
      description "Count a group's huddlz in one organizer lifecycle view"
      argument :group_id, :uuid, allow_nil?: false

      argument :state, :atom do
        allow_nil? false
        constraints one_of: [:live, :draft, :published, :cancelled, :past]
      end

      run fn input, context ->
        __MODULE__
        |> Ash.Query.for_read(:huddlz_for_organizer, %{state: input.arguments.state},
          actor: context.actor
        )
        |> Ash.Query.filter(group_id == ^input.arguments.group_id)
        |> Ash.count()
      end
    end

    action :latest_uncounted_for_group, :struct do
      description "The most recent uncounted huddl in the past fourteen days for an active group"
      constraints instance_of: __MODULE__
      allow_nil? true
      argument :group_id, :uuid, allow_nil?: false

      run fn input, context ->
        cutoff = DateTime.add(DateTime.utc_now(), -14, :day)

        __MODULE__
        |> Ash.Query.for_read(:huddlz_for_organizer, %{state: :past}, actor: context.actor)
        |> Ash.Query.filter(
          group_id == ^input.arguments.group_id and is_nil(group.archived_at) and
            ends_at > ^cutoff and turnout_pending
        )
        |> Ash.Query.sort(ends_at: :desc)
        |> Ash.Query.limit(1)
        |> Ash.read_one()
      end
    end

    update :rsvp do
      change Huddlz.Communities.Changes.RequireActiveGroup
      description "RSVP to this huddl as the current actor"
      require_atomic? false

      change Huddlz.Communities.Huddl.Changes.Rsvp

      change {Huddlz.Communities.Huddl.Changes.NotifyOrganizers,
              when: :rsvp_created, trigger: :rsvp_received}

      change Huddlz.Communities.Huddl.Changes.NotifyRsvpConfirmation
    end

    update :cancel_rsvp do
      change Huddlz.Communities.Changes.RequireActiveGroup
      description "Cancel RSVP or leave waitlist for this huddl as the current actor"
      require_atomic? false

      change Huddlz.Communities.Huddl.Changes.CancelRsvp

      change {Huddlz.Communities.Huddl.Changes.NotifyOrganizers,
              when: :rsvp_cancelled, trigger: :rsvp_cancelled}

      change Huddlz.Communities.Huddl.Changes.PromoteFromWaitlist
    end

    update :leave_waitlist do
      change Huddlz.Communities.Changes.RequireActiveGroup

      description "Leave the waitlist for this huddl as the current actor. A spot they got meanwhile stays theirs."

      require_atomic? false

      change {Huddlz.Communities.Huddl.Changes.CancelRsvp, only: :waitlisted}
    end

    update :join_waitlist do
      change Huddlz.Communities.Changes.RequireActiveGroup
      description "Join the waitlist for this huddl as the current actor when full"
      require_atomic? false

      change Huddlz.Communities.Huddl.Changes.JoinWaitlist
    end

    read :due_for_reminders do
      description "Huddlz where the time came that someone chose to hear about them: a person going, or a member of the group. `SendReminders` settles who is told."

      pagination keyset?: true, required?: false, default_limit: 100

      filter expr(
               published and not cancelled and starts_at > now() and
                 (exists(
                    attendees,
                    fragment(
                      "EXISTS (SELECT FROM unnest(?) AS minutes WHERE ? - make_interval(mins => minutes::int) BETWEEN ? AND now() AT TIME ZONE 'utc')",
                      user.reminder_times,
                      parent(starts_at),
                      parent(reminded_at)
                    )
                  ) or
                    exists(
                      group.group_members,
                      fragment(
                        "EXISTS (SELECT FROM unnest(?) AS minutes WHERE ? - make_interval(mins => minutes::int) BETWEEN ? AND now() AT TIME ZONE 'utc')",
                        user.coming_up_times,
                        parent(starts_at),
                        parent(reminded_at)
                      )
                    ))
             )
    end

    read :still_worth_reminding do
      description "Internal check at delivery: the huddl a queued reminder is about, while it is still ahead at the time the reminder gives and the person is still going, or still has no spot and isn't waiting for one."

      get? true
      argument :id, :uuid, allow_nil?: false
      argument :user_id, :uuid, allow_nil?: false
      argument :starts_at, :utc_datetime_usec, allow_nil?: false
      argument :going, :boolean, allow_nil?: false

      filter expr(
               id == ^arg(:id) and published and not cancelled and
                 starts_at == ^arg(:starts_at) and starts_at > now() and
                 exists(
                   attendees,
                   user_id == ^arg(:user_id) and (not (^arg(:going)) or is_nil(waitlisted_at))
                 ) == ^arg(:going)
             )
    end

    read :still_on do
      description "Internal check at delivery: the huddl a queued notification is about, while it is neither cancelled nor over and, given an attendee, while they have a spot. A draft counts: people with a spot on one are told of changes to it."

      get? true
      argument :id, :uuid, allow_nil?: false
      argument :attendee_id, :uuid

      filter expr(
               id == ^arg(:id) and not cancelled and ends_at > now() and
                 (is_nil(^arg(:attendee_id)) or
                    exists(attendees, user_id == ^arg(:attendee_id) and is_nil(waitlisted_at)))
             )
    end

    read :due_for_join_suggestions do
      description "Huddlz whose join suggestions are timely and have not been sent."

      pagination keyset?: true, required?: false, default_limit: 100

      filter expr(join_suggestion_timely and is_nil(join_suggestions_sent_at))
    end

    read :timely_for_join_suggestion do
      description "Internal check at delivery: the huddl a queued join suggestion is about, while the suggestion is still timely."

      get? true
      argument :id, :uuid, allow_nil?: false
      filter expr(id == ^arg(:id) and join_suggestion_timely)
    end

    update :suggest_joining do
      description "Mark and fan out the join suggestion to this ended huddl's drop-ins. Invoked by the AshOban scheduler."
      require_atomic? false

      change Huddlz.Communities.Huddl.Changes.SuggestJoining
    end

    update :send_reminders do
      description "Send the reminders people chose that have come due for this huddl. Invoked by the AshOban scheduler."
      require_atomic? false

      change Huddlz.Communities.Huddl.Changes.SendReminders
    end
  end

  policies do
    policy action([:count_for_organizer, :latest_uncounted_for_group]) do
      authorize_if actor_present()
    end

    policy action([
             :siblings_in_series,
             :archive_blockers,
             :read_for_group_lifecycle,
             :location_deletion_blockers,
             :get_for_recurrence,
             :get_for_mutation,
             :get_for_lifecycle_transition,
             :timely_for_join_suggestion,
             :still_worth_reminding,
             :still_on
           ]) do
      forbid_if always()
    end

    # Creation policies
    policy action(:create) do
      description "Only group owners and organizers can create huddls"
      authorize_if {Huddlz.Communities.Checks.HoldsGroupRole, role: :organizer, via: :group_id}
    end

    policy action(:copy_source) do
      description "Only a signed-in actor may read a huddl as a copy source"
      authorize_if actor_present()
    end

    # Read policies - visibility filtering is handled by the FilterByVisibility preparation
    # on each read action, which adds database-level filters. We authorize all reads here
    # and rely on the preparation to restrict results.
    policy action_type(:read) do
      description "Users can read huddlz they have access to (filtered by preparation)"
      authorize_if always()
    end

    # Background reminder and suggestion actions run through AshOban with no actor.
    policy action([
             :due_for_reminders,
             :due_for_join_suggestions,
             :send_reminders,
             :suggest_joining
           ]) do
      description "Scheduled huddl maintenance runs from background workers only"
      authorize_if AshOban.Checks.AshObanInteraction
    end

    # RSVP, cancellation, and waitlist all share the same visibility rule
    policy action([:rsvp, :cancel_rsvp, :join_waitlist, :leave_waitlist]) do
      description "Users can manage their attendance on huddlz they have access to, until the huddl ends"
      forbid_unless expr(live)
      authorize_if expr(is_private == false and group.is_public == true)
      authorize_if expr(exists(group.members, id == ^actor(:id)))
    end

    policy action(:update) do
      description "Only group owners and organizers can update active huddlz"

      forbid_unless expr(not published or live)

      authorize_if expr(viewer_organizes_group)
    end

    policy action([:record_turnout, :skip_turnout]) do
      description "Group owners and organizers record turnout once a huddl has ended"

      forbid_unless expr(ended)

      authorize_if expr(viewer_organizes_group)
    end

    policy action([:publish, :cancel]) do
      description "Only group owners and organizers can change a huddl lifecycle"
      authorize_if expr(viewer_organizes_group)
    end

    policy action(:destroy_for_account_deletion) do
      forbid_if always()
    end

    policy action(:destroy) do
      description "Only group owners and organizers can delete an unpublished draft"
      forbid_unless expr(not published)
      authorize_if expr(viewer_organizes_group)
    end
  end

  pub_sub do
    module Phoenix.PubSub
    name Huddlz.PubSub
    prefix "huddl"

    # Subscribers reload with their own actor; never broadcast private access details.
    transform fn notification -> {:huddl_changed, notification.data.id} end

    # A spot given up or released publishes from `HuddlAttendee`, whichever
    # action removed it.
    publish :rsvp, [:id]
    publish :join_waitlist, [:id]
    publish :update, [:id]
    publish :publish, [:id]
    publish :cancel, [:id]
    publish :record_turnout, [:id]
    publish :destroy, [:id]

    # Pages that list a group's huddlz follow all of them at once.
    publish_all :create, ["group", :group_id]
    publish_all :update, ["group", :group_id]
    publish_all :destroy, ["group", :group_id]

    # Discover hears of huddlz it does not list yet.
    publish_all :create, "published", filter: &published?(&1.data)
    publish :publish, "published"
  end

  changes do
    # Loaded before the write, the count is old, and the answer would work out
    # `at_capacity`, `going_count` and `spots_left` from it.
    change after_action(fn _changeset, huddl, _context ->
             {:ok, Ash.Resource.unload(huddl, :rsvp_count)}
           end),
           on: [:update],
           where: action_is([:rsvp, :cancel_rsvp, :update])
  end

  validations do
    validate string_length(:title, min: 3, max: 200) do
      message "Must be between 3 and 200 characters"
    end

    # The dates of a series repeat its title, which may be older than this rule.
    validate {NameRules, attribute: :title, refuse: [:links]} do
      where [
        changing(:title),
        argument_equals(:series_template_id, nil),
        negate(argument_equals(:suppress_update_notification, true))
      ]
    end

    validate compare(:max_attendees, greater_than_or_equal_to: 1) do
      message "Must be at least 1"
    end

    validate compare(:ends_at, greater_than: :starts_at) do
      message "must be after the start time"
    end

    # Scoped to the primary actions so RSVPs and lifecycle transitions on
    # legacy huddlz that predate the address book keep working. Copies get
    # this check from CopyFromHuddl, which can name a removed location.
    validate present(:group_location_id) do
      where [
        action_is([:create, :update]),
        one_of(:event_type, [:in_person, :hybrid]),
        argument_equals(:copied_from_id, nil)
      ]

      message "is required for in-person and hybrid huddlz"
    end

    validate present([:virtual_link]) do
      where [action_is([:create, :update]), attribute_equals(:event_type, :virtual)]
      message "is required for virtual huddlz"
    end

    validate present([:virtual_link]) do
      where [action_is([:create, :update]), attribute_equals(:event_type, :hybrid)]
      message "is required for hybrid huddlz"
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :title, :string do
      allow_nil? false
      public? true
    end

    attribute :description, :string do
      filterable? false
      sortable? false
      public? true
      constraints max_length: 5000
    end

    attribute :previous_starts_at, :utc_datetime do
      writable? false
      description "Immediately previous published start; no historical backfill"
    end

    attribute :previous_time_zone, :string do
      writable? false
      description "Time zone used to display the previous published start"
    end

    attribute :starts_at, :utc_datetime do
      allow_nil? false
      public? true
    end

    attribute :ends_at, :utc_datetime do
      allow_nil? false
      public? true
    end

    attribute :time_zone, :string do
      allow_nil? false
      public? true
      constraints min_length: 1, max_length: 100
    end

    attribute :event_type, :atom do
      allow_nil? false
      public? true
      constraints one_of: [:in_person, :virtual, :hybrid]
      default :in_person
    end

    attribute :physical_location, :string do
      filterable? false
      sortable? false
      public? true
      constraints max_length: 606
    end

    attribute :place_id, :string do
      description "Google place id snapshotted from the saved location, used for map links"
      constraints max_length: 300
    end

    attribute :virtual_link, :string do
      sensitive? true
      sortable? false
      filterable? false
      constraints max_length: 2048
    end

    attribute :is_private, :boolean do
      allow_nil? false
      public? true
      default false
    end

    attribute :thumbnail_url, :string do
      public? true
    end

    attribute :max_attendees, :integer do
      public? true
    end

    attribute :published_at, :utc_datetime_usec do
      public? true

      description "When an organizer published the huddl. A draft has none."
    end

    attribute :cancelled_at, :utc_datetime_usec do
      public? true

      description "When an organizer called the huddl off. Its publication stays on record."
    end

    attribute :cancellation_reason, :string do
      public? true
      sortable? false
      filterable? false
      constraints max_length: 1000
    end

    attribute :latitude, :float do
      description "Geocoded latitude of physical_location or inherited from group"
      constraints min: -90, max: 90
    end

    attribute :longitude, :float do
      description "Geocoded longitude of physical_location or inherited from group"
      constraints min: -180, max: 180
    end

    attribute :turnout_in_room, :integer do
      public? true
      sortable? false
      filterable? false
      constraints min: 0
      description "Organizer's count of people in the room. See ADR 0003."
    end

    attribute :turnout_on_call, :integer do
      public? true
      sortable? false
      filterable? false
      constraints min: 0
      description "Organizer's count of people on the call. See ADR 0003."
    end

    attribute :turnout_recorded_at, :utc_datetime_usec do
      public? true
      sortable? false
      filterable? false
      description "When turnout was last recorded; nil until an organizer records it."
    end

    attribute :turnout_skipped_at, :utc_datetime_usec do
      public? true
      sortable? false
      filterable? false
      description "When an organizer dismissed the turnout prompt without recording."
    end

    attribute :join_suggestions_sent_at, :utc_datetime_usec do
      description "Stamped when the join suggestion has gone out to this ended huddl's drop-ins. Huddlz that ended before the suggestion worked were stamped by migrations, so nobody is emailed about them."
    end

    attribute :reminded_at, :utc_datetime_usec do
      description "Reminders due by this time are out, or were never sent because the huddl was drafted or moved after it. Later ones are still to come."
      allow_nil? false
      default &DateTime.utc_now/0
    end

    create_timestamp :inserted_at, public?: true
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :creator, Huddlz.Accounts.User do
      read_action :read_for_others
      allow_nil? false
    end

    belongs_to :published_by, Huddlz.Accounts.User do
      read_action :read_for_others
    end

    belongs_to :cancelled_by, Huddlz.Accounts.User do
      read_action :read_for_others
    end

    belongs_to :group, Huddlz.Communities.Group do
      read_action :read_with_archived
      attribute_public? false
      allow_nil? false
      public? true
    end

    belongs_to :group_location, Huddlz.Communities.GroupLocation

    # A huddl's series is a series of its own group. Every action that links
    # the two keeps them in one group, and nothing in the database does, so
    # the series is also read by its home group: a row naming a series of any
    # other group has none.
    belongs_to :huddl_template, Huddlz.Communities.HuddlTemplate do
      filter expr(group_id == parent(group_id))
    end

    has_many :attendees, Huddlz.Communities.HuddlAttendee

    has_many :updates, Huddlz.Communities.HuddlUpdate

    has_many :messages, Huddlz.Communities.HuddlMessage

    has_many :huddl_cover_images, Huddlz.Communities.HuddlCoverImage

    has_many :organizer_blocks, Huddlz.Accounts.UserBlock do
      description "Blocks people have placed on this huddl's organizer"
      source_attribute :creator_id
      destination_attribute :blocked_user_id
    end
  end

  calculations do
    calculate :in_series, :boolean do
      description "Whether the huddl is part of a recurring series of its own group."

      # Asked of the series, never of the id on the huddl's row: a row can
      # name a series its group does not have, and that huddl is a one-off.
      calculation expr(exists(huddl_template, true))
    end

    calculate :attendance_state, :string do
      public? true
      description "The current caller's attendance: none, waitlisted, or confirmed"

      calculation expr(
                    cond do
                      exists(attendees, user_id == ^actor(:id) and not is_nil(waitlisted_at)) ->
                        "waitlisted"

                      exists(attendees, user_id == ^actor(:id) and is_nil(waitlisted_at)) ->
                        "confirmed"

                      true ->
                        "none"
                    end
                  )
    end

    calculate :organized_by_me, :boolean do
      public? true
      description "Whether the current caller organized this huddl"
      calculation expr(not is_nil(^actor(:id)) and creator_id == ^actor(:id))
    end

    calculate :viewer_organizes_group, :boolean do
      description "Whether the viewer owns or organizes the hosting group"

      calculation expr(
                    not is_nil(^actor(:id)) and
                      (group.owner_id == ^actor(:id) or
                         exists(
                           group.group_members,
                           user_id == ^actor(:id) and role == :organizer
                         ))
                  )
    end

    calculate :gallery_visible, :boolean do
      description "Whether the viewer can open the completed huddl's gallery"

      calculation expr(
                    ended and
                      (viewer_organizes_group or
                         exists(attendees, user_id == ^actor(:id) and is_nil(waitlisted_at)))
                  )
    end

    calculate :updates_visible, :boolean do
      description """
      Whether the viewer can read the organizers' updates: they run the group, or
      they have an RSVP and the huddl is still open to them.
      """

      calculation expr(
                    viewer_organizes_group or
                      (exists(attendees, user_id == ^actor(:id) and is_nil(waitlisted_at)) and
                         (is_publicly_visible or exists(group.members, id == ^actor(:id))))
                  )
    end

    calculate :chat_visible, :boolean do
      description "Whether the viewer can read the chat: they're signed in, and the huddl is open to them"

      calculation expr(
                    not is_nil(^actor(:id)) and
                      (viewer_organizes_group or is_publicly_visible or
                         exists(group.members, id == ^actor(:id)))
                  )
    end

    calculate :takes_messages, :boolean do
      description "Whether updates and chat messages can be sent: until a week after the huddl ends"
      calculation expr(published and not cancelled and ends_at > ago(7, :day))
    end

    calculate :published, :boolean do
      description "The huddl was published at some point. A cancelled huddl still was; a draft never has been."

      calculation expr(not is_nil(published_at))
    end

    calculate :cancelled, :boolean do
      calculation expr(not is_nil(cancelled_at))
    end

    calculate :live, :boolean do
      description "Published, not cancelled, and its end time has not passed."

      calculation expr(published and not cancelled and ends_at > now())
    end

    calculate :ended, :boolean do
      description "Published, not cancelled, and its end time has passed. Nothing is stored when that happens."

      calculation expr(published and not cancelled and ends_at <= now())
    end

    calculate :join_suggestion_timely, :boolean do
      description "A join suggestion goes out a day after a huddl ends. Past a week it is stale: whatever held it up, nobody is told about a huddl that old."

      calculation expr(
                    published and not cancelled and ends_at <= ago(1, :day) and
                      ends_at > ago(7, :day)
                  )
    end

    calculate :status, :atom do
      public? true
      constraints one_of: [:draft, :upcoming, :in_progress, :completed, :cancelled]

      description "Where the huddl stands right now: draft, upcoming, in_progress, completed (its end time has passed) or cancelled."

      calculation expr(
                    cond do
                      cancelled -> :cancelled
                      not published -> :draft
                      ended -> :completed
                      starts_at > now() -> :upcoming
                      true -> :in_progress
                    end
                  )
    end

    calculate :can_read_virtual_link, :boolean do
      description "Whether the actor may read the stored link, including organizer editing access"

      calculation expr(
                    group.owner_id == ^actor(:id) or
                      exists(group.group_members, user_id == ^actor(:id) and role == :organizer) or
                      (live and
                         exists(attendees, user_id == ^actor(:id) and is_nil(waitlisted_at)))
                  )
    end

    calculate :visible_virtual_link, :string do
      description """
      Returns the virtual link for published huddlz that have not ended, only to
      group organizers or actors with a confirmed RSVP. Waitlisted attendance rows
      do not grant access.
      """

      public? true
      sortable? false
      filterable? false

      calculation expr(
                    if live and
                         can_read_virtual_link do
                      virtual_link
                    else
                      nil
                    end
                  )
    end

    calculate :distance_miles, :float do
      description "Miles from the place being searched; null without one and for virtual huddlz"
      public? true
      calculation Huddlz.Communities.Huddl.Calculations.DistanceMiles
    end

    calculate :searchable_details, :string do
      description "What search matches besides the title: only what the viewer may read."

      calculation expr(
                    if has_readable_group do
                      string_join(
                        [description, group.name, location_name, physical_location],
                        "\n"
                      )
                    end
                  )
    end

    calculate :is_publicly_visible, :boolean do
      description "Whether anyone can open this huddl's detail page"

      calculation expr(
                    published and
                      is_private == false and group.is_public == true and
                      is_nil(group.archived_at)
                  )
    end

    calculate :at_capacity, :boolean do
      public? true
      description "Whether the huddl has reached max_attendees (no open seats remain)"
      calculation expr(not is_nil(max_attendees) and rsvp_count >= max_attendees)
    end

    calculate :going_count, :integer do
      public? true
      allow_nil? false
      sortable? false
      filterable? false
      description "How many people have an RSVP, not counting the waitlist"
      calculation expr(rsvp_count)
    end

    calculate :spots_left, :integer do
      public? true
      sortable? false
      filterable? false
      description "How many more people can RSVP; null when there is no limit"
      calculation expr(if at_capacity, do: 0, else: max_attendees - rsvp_count)
    end

    calculate :turnout_pending, :boolean do
      description "Whether the organizer should still be prompted to record turnout"
      sortable? false
      calculation expr(is_nil(turnout_recorded_at) and is_nil(turnout_skipped_at))
    end

    calculate :turnout_total, :integer do
      public? true
      sortable? false
      filterable? false
      description "People in the room plus people on the call; nil until turnout is recorded"
      calculation {Huddlz.Communities.Huddl.Calculations.Turnout, field: :total}
    end

    calculate :show_rate, :integer do
      public? true
      sortable? false
      filterable? false

      description "Turnout as a whole-number percentage of RSVPs (waitlist excluded); can exceed 100"

      calculation {Huddlz.Communities.Huddl.Calculations.Turnout, field: :show_rate}
    end

    calculate :display_image_url, :string do
      description "Returns huddl's image, falling back to group image if none"
      calculation Huddlz.Communities.Huddl.Calculations.DisplayImageUrl
    end

    calculate :image_url, :string do
      public? true
      sortable? false
      filterable? false

      description "Absolute artwork URL using the huddl image, then group image; null without artwork"

      calculation Huddlz.Communities.Huddl.Calculations.ImageUrl
    end
  end

  aggregates do
    exists :has_readable_group, :group do
      description "Whether the viewer can open this huddl's hosting group"
      read_action :read_with_archived
    end

    # Capacity counts every spot, including spots whose holder the viewer cannot see.
    count :rsvp_count, :attendees do
      authorize? false
      filter expr(is_nil(waitlisted_at))
    end

    first :first_guest_id, :attendees, :user_id do
      description "Who RSVPd first of the people still going, not counting the huddl's creator."
      authorize? false
      sort rsvped_at: :asc
      filter expr(is_nil(waitlisted_at) and user_id != parent(creator_id))
    end

    count :waitlist_count, :attendees do
      authorize? false
      filter expr(not is_nil(waitlisted_at))
    end

    count :update_count, :updates do
      description "How many updates the organizers have sent. Anyone can see how many; only people going can read them."
      public? true
      authorize? false
    end

    count :message_count, :messages do
      description "How many messages are in the chat. Visitors see how many; people sign in to read them."
      authorize? false
      filter expr(not hidden)
    end

    first :current_image_url, :huddl_cover_images, :thumbnail_path do
      description "Returns the thumbnail path of the huddl's current image"
      sort inserted_at: :desc
      filter expr(is_nil(deleted_at))
    end

    # The authorized parent read identifies the current cover for display or copying.
    first :current_cover_image_id, :huddl_cover_images, :id do
      description "The huddl's current cover image"
      authorize? false
      sort inserted_at: :desc
      filter expr(is_nil(deleted_at))
    end

    # The address book is readable only by the people who run the group. A
    # huddl still names its own place to everyone who can see the huddl.
    # Only a location of the huddl's own group is ever named, whatever id an
    # older row may carry.
    first :location_name, :group_location, :name do
      description "The name of the address book location this huddl meets at"
      authorize? false
      filter expr(group_id == parent(group_id))
    end
  end
end
