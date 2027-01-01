defmodule Huddlz.Outside.Visit do
  @moduledoc """
  One row per visitor per UTC day for each of two pages, Outside and Discover,
  and whether they opened a huddl from there and RSVPd to it. It is there to
  compare the two, and holds nothing else: not which huddl, not the time
  (docs/adr/0015-outside-and-discover-are-compared-by-day.md).

  A visitor who isn't signed in is a code that is different every day, so
  nobody can be followed from one day to the next. `HuddlzWeb.CountVisit`
  writes them, and only `Huddlz.Outside.Usage` reads them.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Outside,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "outside_visits"
    repo Huddlz.Repo

    references do
      reference :user, on_delete: :delete, index?: true
    end
  end

  actions do
    defaults [:read, :destroy]

    create :visit do
      accept [:page, :visitor]
      upsert? true
      upsert_identity :one_per_day
      upsert_fields [:page]
      change relate_actor(:user, allow_nil?: true)
    end

    create :open do
      accept [:page, :visitor]
      upsert? true
      upsert_identity :one_per_day
      upsert_fields [:opened]
      change relate_actor(:user, allow_nil?: true)
      change set_attribute(:opened, true)
    end

    create :rsvp do
      accept [:page, :visitor]
      upsert? true
      upsert_identity :one_per_day
      upsert_fields [:opened, :rsvped]
      change relate_actor(:user, allow_nil?: true)
      change set_attribute(:opened, true)
      change set_attribute(:rsvped, true)
    end
  end

  policies do
    policy action([:visit, :open, :rsvp]) do
      description "Everyone is counted as themselves"
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if actor_attribute_equals(:role, :admin)
    end

    policy action_type(:destroy) do
      description "Only with the account it belongs to"
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :page, :atom do
      allow_nil? false
      constraints one_of: [:outside, :discover]
    end

    attribute :day, :date, allow_nil?: false, default: &Date.utc_today/0
    attribute :visitor, :string, allow_nil?: false
    attribute :opened, :boolean, allow_nil?: false, default: false
    attribute :rsvped, :boolean, allow_nil?: false, default: false
  end

  relationships do
    belongs_to :user, Huddlz.Accounts.User
  end

  identities do
    identity :one_per_day, [:day, :page, :visitor]
  end
end
