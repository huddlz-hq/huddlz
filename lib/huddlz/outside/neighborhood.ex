defmodule Huddlz.Outside.Neighborhood do
  @moduledoc """
  A few kilometers of real streets, buildings and shores, as a paper model.
  `Huddlz.Outside.FindNeighborhoods` makes one wherever a huddl is coming up
  that none of them covers.

  Staff can rename one, since a map doesn't always know what people call a
  place, and hide one. A hidden one still covers its huddlz, so it isn't made
  again.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Outside,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  alias Huddlz.Outside.Paper

  # The paper fades away toward its edge.
  @rim 330

  postgres do
    table "outside_neighborhoods"
    repo Huddlz.Repo

    references do
      reference :area, on_delete: :delete, index?: true
    end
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
      accept [:name, :latitude, :longitude, :reach, :map, :area_id]
    end

    update :rename do
      accept [:name]
    end

    update :hide do
      accept []
      change set_attribute(:hidden, true)
    end

    update :show do
      accept []
      change set_attribute(:hidden, false)
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if expr(not hidden)
      authorize_if actor_attribute_equals(:role, :admin)
    end

    policy action(:add) do
      description "Only FindNeighborhoods adds them"
      forbid_if always()
    end

    policy action_type(:update) do
      authorize_if actor_attribute_equals(:role, :admin)
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :name, :string do
      allow_nil? false
      constraints max_length: 60
    end

    attribute :latitude, :float, allow_nil?: false
    attribute :longitude, :float, allow_nil?: false

    attribute :reach, :integer do
      description "How many meters it goes from its middle"
      allow_nil? false
    end

    attribute :map, :binary do
      description "What Huddlz.Outside.Paper made of it, as gzipped JSON"
      allow_nil? false
      select_by_default? false
    end

    attribute :hidden, :boolean, allow_nil?: false, default: false

    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :area, Huddlz.Outside.Area, allow_nil?: false
  end

  @doc """
  The one of `neighborhoods` a spot lies in, and where: how many meters east
  and south of its middle. Nil when none of them covers it. Where two overlap
  it is the one with the spot closer to its middle.
  """
  def holding(neighborhoods, spot) do
    neighborhoods
    |> Enum.map(fn %{latitude: latitude, longitude: longitude, reach: reach} = neighborhood ->
      {x, z} = Paper.meters(spot, {latitude, longitude})
      {:math.sqrt(x * x + z * z) / (reach - @rim), neighborhood, {x, z}}
    end)
    |> Enum.min_by(&elem(&1, 0), fn -> nil end)
    |> case do
      {far, neighborhood, at} when far < 1 -> {neighborhood, at}
      _none -> nil
    end
  end
end
