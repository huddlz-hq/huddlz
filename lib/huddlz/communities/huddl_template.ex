defmodule Huddlz.Communities.HuddlTemplate do
  @moduledoc """
  A recurring series: the schedule its huddlz repeat on. It belongs to the
  group of the huddl that started it and never holds another group's huddl.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Communities,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshPaperTrail.Resource],
    # The primary read settles series written without a group, on purpose:
    # it is the read a huddl's series is loaded through.
    primary_read_warning?: false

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
      prepare Huddlz.Communities.HuddlTemplate.Preparations.SettleHomes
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

    # A series is read through the one group it belongs to, by the people who
    # can read that group. Carrying its id on a huddl elsewhere opens nothing.
    policy action_type(:read) do
      authorize_if expr(group.is_public == true and is_nil(group.archived_at))
      authorize_if relates_to_actor_via([:group, :members])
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

    # Only huddlz of the series' own group; see Huddl's :huddl_template.
    has_many :huddlz, Huddlz.Communities.Huddl do
      destination_attribute :huddl_template_id
      filter expr(group_id == parent(group_id))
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
