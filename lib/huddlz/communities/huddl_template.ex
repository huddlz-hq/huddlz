defmodule Huddlz.Communities.HuddlTemplate do
  @moduledoc """
  A recurring series: the schedule its huddlz repeat on.

  A series belongs to one group, its home: the group of the earliest-created
  huddl that carries it. The huddl that starts a series is created with it and
  its later dates are created after it in the same group, so that is the group
  the series started in.

  The home is stored in `group_id` when the series starts. `home_group_id`
  reads it, and works it out by the rule for a series written without one (by
  a server of the release before `group_id`, while a release rolls out).
  Everything that asks whose a series is asks `home_group_id`.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Communities,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshPaperTrail.Resource]

  postgres do
    table "huddl_templates"
    repo Huddlz.Repo

    references do
      reference :group, on_delete: :delete
    end

    custom_indexes do
      index [:group_id]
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

  actions do
    read :read do
      primary? true
    end

    create :create do
      primary? true

      # Required here rather than by the column: while a release rolls out,
      # servers of the one before still start series without a group.
      require_attributes [:group_id]

      accept [
        :group_id,
        :repeat_until,
        :interval,
        :unit,
        :starts_at_local,
        :ends_at_local,
        :time_zone
      ]

      argument :frequency, :atom do
        allow_nil? true
        constraints one_of: [:weekly, :every_two_weeks, :monthly]
      end

      change Huddlz.Communities.HuddlTemplate.Changes.SetRecurrenceFromFrequency
    end

    update :update do
      primary? true

      accept [
        :repeat_until,
        :interval,
        :unit,
        :starts_at_local,
        :ends_at_local,
        :time_zone
      ]

      argument :frequency, :atom do
        allow_nil? true
        constraints one_of: [:weekly, :every_two_weeks, :monthly]
      end

      change Huddlz.Communities.HuddlTemplate.Changes.SetRecurrenceFromFrequency
      require_atomic? false
    end
  end

  policies do
    # Templates are managed through huddl actions.
    policy action_type([:create, :update, :destroy]) do
      forbid_if always()
    end

    # A series is read through its home group, by the people who can read
    # that group. Carrying its id on a huddl elsewhere opens nothing.
    policy action_type(:read) do
      authorize_if expr(home_group.is_public == true and is_nil(home_group.archived_at))
      authorize_if relates_to_actor_via([:home_group, :members])
    end
  end

  validations do
    validate Huddlz.TimeZone.Validation
  end

  attributes do
    uuid_primary_key :id

    attribute :repeat_until, :utc_datetime do
      allow_nil? false
    end

    attribute :interval, :integer do
      allow_nil? false
      constraints min: 1
      default 1
    end

    attribute :unit, :atom do
      allow_nil? false
      constraints one_of: [:week, :month]
      default :week
    end

    attribute :starts_at_local, :naive_datetime do
      allow_nil? false
    end

    attribute :ends_at_local, :naive_datetime do
      allow_nil? false
    end

    attribute :time_zone, :string do
      allow_nil? false
      constraints min_length: 1, max_length: 100
    end
  end

  relationships do
    belongs_to :group, Huddlz.Communities.Group do
      read_action :read_with_archived
      attribute_type :uuid
      allow_nil? true
    end

    has_one :home_group, Huddlz.Communities.Group do
      read_action :read_with_archived
      no_attributes? true
      filter expr(id == parent(home_group_id))
    end

    # Only huddlz of the series' home group; see Huddl's :huddl_template.
    has_many :huddlz, Huddlz.Communities.Huddl do
      destination_attribute :huddl_template_id
      filter expr(group_id == parent(home_group_id))
    end
  end

  calculations do
    calculate :home_group_id, :uuid do
      description "The group the series belongs to."

      # COALESCE stops at the stored group, so the search for the earliest
      # huddl runs only for a series written without one.
      calculation expr(
                    fragment(
                      """
                      COALESCE(?, (
                        SELECT h.group_id
                        FROM huddlz AS h
                        WHERE h.huddl_template_id = ?
                        ORDER BY h.inserted_at ASC, h.id ASC
                        LIMIT 1
                      ))
                      """,
                      group_id,
                      id
                    )
                  )
    end
  end

  @doc """
  Returns the form-facing cadence represented by an explicit interval and unit.
  """
  def cadence(%__MODULE__{interval: 1, unit: :week}), do: :weekly
  def cadence(%__MODULE__{interval: 2, unit: :week}), do: :every_two_weeks
  def cadence(%__MODULE__{interval: 1, unit: :month}), do: :monthly

  def wall_clock_schedule(%{starts_at: starts_at, ends_at: ends_at, time_zone: time_zone}) do
    %{
      starts_at_local: local_naive(starts_at, time_zone),
      ends_at_local: local_naive(ends_at, time_zone),
      time_zone: time_zone
    }
  end

  defp local_naive(datetime, time_zone) do
    datetime
    |> DateTime.shift_zone!(time_zone)
    |> DateTime.to_naive()
  end
end
