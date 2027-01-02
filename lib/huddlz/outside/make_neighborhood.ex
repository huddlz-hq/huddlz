defmodule Huddlz.Outside.MakeNeighborhood do
  @moduledoc """
  Makes the neighborhood around a spot where a huddl is coming up, and the
  area it lies in if that is new too.

  A spot is tried once a week at most, so one that is out in the woods, with
  no streets to walk, doesn't keep asking for a map.
  """

  use Oban.Worker,
    queue: :neighborhoods,
    max_attempts: 5,
    unique: [period: {7, :days}, states: :all, keys: [:latitude, :longitude]]

  alias Huddlz.Outside
  alias Huddlz.Outside.Neighborhood
  alias Huddlz.Outside.OpenStreetMap
  alias Huddlz.Outside.Paper

  @reach 1800

  # A neighborhood this close to the edge of an area gets an area of its own.
  @margin 4000

  @doc "The job that makes the neighborhood a huddl needs."
  def around(huddl) do
    # A hundred meters or so apart is the same spot.
    new(%{
      latitude: Float.round(huddl.latitude, 3),
      longitude: Float.round(huddl.longitude, 3),
      time_zone: huddl.time_zone
    })
  end

  # The map server may be busy for a while: 5, 20, 45 and 80 minutes.
  @impl Oban.Worker
  def backoff(%Oban.Job{attempt: attempt}), do: attempt * attempt * 5 * 60

  @impl Oban.Worker
  def timeout(_job), do: :timer.minutes(10)

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"latitude" => latitude, "longitude" => longitude}} = job) do
    spot = {latitude, longitude}
    neighborhoods = Outside.list_neighborhoods!(authorize?: false)

    if Neighborhood.holding(neighborhoods, spot), do: :ok, else: make(spot, neighborhoods, job)
  end

  defp make(spot, neighborhoods, job) do
    with {:ok, pieces} <- OpenStreetMap.around(spot, @reach, &Paper.pieces(&1, spot, @reach)),
         %{} = map <- Paper.neighborhood(pieces, @reach),
         {:ok, area} <- area(spot, job) do
      names = Paper.names(pieces) ++ ["New neighborhood"]
      taken = for %{area_id: id, name: name} <- neighborhoods, id == Map.get(area, :id), do: name
      name = Enum.find(names, hd(names), &(&1 not in taken))

      add(area, %{
        name: String.slice(name, 0, 60),
        latitude: elem(spot, 0),
        longitude: elem(spot, 1),
        reach: @reach,
        map: pack(map)
      })
    else
      nil -> {:cancel, "no streets to walk"}
      {:error, :too_big} -> {:cancel, "too much to download"}
      {:error, reason} -> {:error, reason}
    end
  end

  # The area the spot lies in, or what a new one needs.
  defp area(spot, job) do
    Outside.list_areas!(authorize?: false)
    |> Enum.map(fn area ->
      {x, z} = Paper.meters(spot, {area.latitude, area.longitude})

      {max(abs(x) / (Paper.area_reach().x - @margin), abs(z) / (Paper.area_reach().z - @margin)),
       area}
    end)
    |> Enum.min_by(&elem(&1, 0), fn -> nil end)
    |> case do
      {far, area} when far < 1 -> {:ok, area}
      _none -> new_area(spot, job)
    end
  end

  defp new_area(spot, %{attempt: attempt, max_attempts: most, args: %{"time_zone" => time_zone}}) do
    case OpenStreetMap.area(spot, &Paper.area_pieces(&1, spot)) do
      {:ok, pieces} -> {:ok, area(pieces, spot, time_zone)}
      # Blank paper around it is better than no neighborhood.
      {:error, _reason} when attempt == most -> {:ok, area([], spot, time_zone)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp area(pieces, {latitude, longitude} = spot, time_zone) do
    %{
      name: Paper.city(pieces),
      latitude: latitude,
      longitude: longitude,
      time_zone: time_zone,
      map: pieces |> Paper.area(spot) |> pack()
    }
  end

  defp add(area, neighborhood) do
    Huddlz.Repo.transact(fn ->
      with {:ok, area} <- keep(area, neighborhood),
           do:
             neighborhood
             |> Map.put(:area_id, area.id)
             |> Outside.add_neighborhood(authorize?: false)
    end)
  end

  defp keep(%Outside.Area{} = area, _neighborhood), do: {:ok, area}

  defp keep(area, neighborhood) do
    area
    |> Map.update!(:name, &(&1 || neighborhood.name))
    |> Outside.add_area(authorize?: false)
  end

  defp pack(map), do: map |> Jason.encode_to_iodata!() |> :zlib.gzip()
end
