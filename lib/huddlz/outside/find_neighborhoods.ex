defmodule Huddlz.Outside.FindNeighborhoods do
  @moduledoc """
  Looks for public huddlz coming up where Outside has no neighborhood yet, and
  has `MakeNeighborhood` make one around each.
  """

  use Oban.Worker, queue: :default, max_attempts: 1

  alias Huddlz.Communities
  alias Huddlz.Outside
  alias Huddlz.Outside.MakeNeighborhood
  alias Huddlz.Outside.Neighborhood

  @impl Oban.Worker
  def perform(_job) do
    neighborhoods = Outside.list_neighborhoods!(authorize?: false)

    spots()
    |> Enum.reject(&Neighborhood.holding(neighborhoods, {&1.latitude, &1.longitude}))
    |> Enum.map(&MakeNeighborhood.around/1)
    |> Enum.uniq_by(& &1.changes.args)
    |> Enum.each(&Oban.insert!/1)
  end

  # Where anyone can go and meet people, the soonest first.
  defp spots do
    Communities.search_huddlz!("", :upcoming, nil, nil, nil, nil, nil, %{},
      actor: nil,
      page: false,
      query: [
        filter: [
          is_publicly_visible: true,
          event_type: [not_eq: :virtual],
          latitude: [is_nil: false],
          longitude: [is_nil: false]
        ],
        sort: [starts_at: :asc],
        select: [:latitude, :longitude, :time_zone]
      ]
    )
  end
end
