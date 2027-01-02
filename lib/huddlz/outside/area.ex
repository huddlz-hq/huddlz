defmodule Huddlz.Outside.Area do
  @moduledoc """
  A part of the country, about a hundred kilometers across, as it looks from
  far above: its shores, big waters and highways. Its neighborhoods lie in it,
  and a visitor sees one area at a time.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Outside,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "outside_areas"
    repo Huddlz.Repo
  end

  actions do
    defaults [:read]

    read :map do
      argument :id, :uuid, allow_nil?: false
      get? true
      filter expr(id == ^arg(:id))
      prepare build(select: [:id, :map])
    end

    create :add do
      accept [:name, :latitude, :longitude, :time_zone, :map]
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if always()
    end

    policy action(:add) do
      description "Only FindNeighborhoods adds them"
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :name, :string, allow_nil?: false
    attribute :latitude, :float, allow_nil?: false
    attribute :longitude, :float, allow_nil?: false
    attribute :time_zone, :string, allow_nil?: false

    attribute :map, :binary do
      description "What Huddlz.Outside.Paper made of it, as gzipped JSON"
      allow_nil? false
      select_by_default? false
    end

    create_timestamp :inserted_at
  end

  relationships do
    has_many :neighborhoods, Huddlz.Outside.Neighborhood
  end
end
