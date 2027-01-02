defmodule Huddlz.Outside.Paper do
  @moduledoc """
  Turns OpenStreetMap elements into the paper models Outside folds up: one
  neighborhood with its streets, buildings, parks and shores, or a whole area
  as it looks from far above.

  `assets/js/outside/unpack.mjs` reads them. Every position is the step from
  the one before it, in half meters for a neighborhood and ten meters for an
  area, which packs into far fewer bytes.
  """

  import Huddlz.Outside.Shapes

  @source "© OpenStreetMap contributors, ODbL"
  @meters_per_degree 110_574

  # How much of a street there is, from a motorway to a footpath. People walk
  # along everything from 2 on.
  @roads %{
    "motorway" => 0,
    "motorway_link" => 1,
    "trunk_link" => 1,
    "trunk" => 2,
    "primary" => 2,
    "secondary" => 3,
    "tertiary" => 4,
    "residential" => 5,
    "unclassified" => 5,
    "living_street" => 5,
    "pedestrian" => 6,
    "cycleway" => 7,
    "footway" => 7
  }

  @towns ~w(city town village suburb quarter hamlet)

  @area_unit 10
  @area_reach %{x: 52_000, z: 64_000}

  @doc "How far an area goes from its middle, east or west and north or south."
  def area_reach, do: @area_reach

  @doc "East and south of a middle, in meters."
  def meters({latitude, longitude}, {middle_latitude, middle_longitude}) do
    {(longitude - middle_longitude) * :math.cos(middle_latitude * :math.pi() / 180) * 111_320,
     -(latitude - middle_latitude) * @meters_per_degree}
  end

  # ---------- a neighborhood ----------

  @doc """
  What one element adds to a neighborhood around `middle` that goes `reach`
  meters. Most of an element is thrown away here, so a big download never has
  to fit in memory twice.
  """
  def pieces(%{"tags" => tags} = element, middle, reach) do
    at = &meters(&1, middle)

    if building?(tags),
      do: buildings(element, tags, at, reach),
      else: ground(element, tags, at, reach)
  end

  def pieces(_element, _middle, _reach), do: []

  # Everything that isn't a building, by the first of its tags that says what it is.
  defp ground(element, %{"natural" => "coastline"}, at, _reach),
    do: for(line <- lines(element, at), do: {:coast, line})

  defp ground(element, %{"natural" => "water"}, at, reach), do: water(element, at, reach)

  defp ground(element, %{"natural" => "beach"}, at, _reach),
    do: for(sand <- shapes(element, at, 3), do: {:sand, sand})

  defp ground(element, %{"natural" => "wetland"}, at, reach), do: wetland(element, at, reach)
  defp ground(element, %{"leisure" => _} = tags, at, reach), do: park(element, tags, at, reach)
  defp ground(element, %{"man_made" => "pier"}, at, reach), do: piers(element, at, reach)

  defp ground(element, %{"highway" => kind} = tags, at, reach) when is_map_key(@roads, kind),
    do: roads(element, tags, at, reach)

  defp ground(element, %{"place" => _} = tags, at, reach), do: named(element, tags, at, reach)
  defp ground(_element, _tags, _at, _reach), do: []

  @doc "The neighborhood that `pieces` make up, or nil where there are no streets to walk."
  def neighborhood(pieces, reach) do
    found = Enum.group_by(pieces, &elem(&1, 0), &elem(&1, 1))
    pieces = &Map.get(found, &1, [])
    rim = reach + 300
    sea = shore(pieces.(:coast), {-rim, -rim, rim, rim}, 3, 500)
    {nodes, edges, streets} = streets(pieces.(:road), reach)

    if Enum.count(edges, fn {_, _, kind, _} -> kind >= 2 end) >= 20 do
      %{
        source: @source,
        reach: reach,
        buildings: pack_buildings(pieces.(:building)),
        water: Enum.map(pieces.(:water) ++ sea, &pack_shape/1),
        parks: Enum.map(pieces.(:park), fn {kind, shape} -> [kind | pack_shape(shape)] end),
        sand: Enum.map(pieces.(:sand), &pack_shape/1),
        piers: Enum.map(pieces.(:pier), fn {area, line} -> [area | steps(line)] end),
        places: pieces.(:park_name),
        nodes: steps(nodes),
        edges: pack_edges(edges, List.to_tuple(nodes)),
        streets: streets
      }
    end
  end

  @doc """
  What people could call this neighborhood, the best name first: a town or a
  part of one, then a smaller place, then the street with the most of itself
  here. Nearer ones come before those farther away.
  """
  def names(pieces) do
    places =
      for {:name, {name, size, {x, z}}} <- pieces do
        {if(size in @towns, do: 0, else: 1), :math.sqrt(x * x + z * z), name}
      end

    streets =
      for(
        {:road, %{kind: kind, name: name, line: line}} when is_binary(name) <- pieces,
        kind in 2..5,
        do: {name, length(line)}
      )
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.sort_by(fn {name, lengths} -> {-Enum.sum(lengths), name} end)
      |> Enum.map(&elem(&1, 0))

    places = places |> Enum.sort() |> Enum.map(&elem(&1, 2))
    Enum.reject(places, &(&1 =~ ~r/condominiums?|apartments?/i)) ++ streets
  end

  defp building?(tags),
    do: tags["building"] not in [nil, "", "no"] or tags["historic"] == "fort"

  defp buildings(element, tags, at, reach) do
    fort? = tags["historic"] == "fort"

    for [ring | _] <- shapes(element, at, 1.4),
        size = abs(area(ring)),
        middle = middle(ring),
        size >= 60 and inside?(middle, reach) and not (fort? and size > 30_000) do
      {:building, {nearest(height(tags, fort?, size)), ring, middle}}
    end
  end

  # As tall as it says it is, or as a building of its size tends to be.
  defp height(tags, fort?, size) do
    levels = number(tags["building:levels"]) * 3.4

    cond do
      (meters = number(tags["height"])) != 0 -> meters
      levels != 0 -> levels
      fort? -> 10
      size > 1500 -> 11
      size > 400 -> 8
      true -> 5
    end
  end

  defp number(text) when is_binary(text) do
    case Float.parse(text) do
      {number, _unit} -> number
      :error -> 0
    end
  end

  defp number(_none), do: 0

  defp water(element, at, reach) do
    for [ring | _] = shape <- shapes(element, at, 3),
        abs(area(ring)) > 700 and Enum.any?(ring, &inside?(&1, reach + 200)),
        do: {:water, shape}
  end

  defp wetland(element, at, reach),
    do: for(shape <- greens(element, at, reach, 6, 3000), do: {:park, {2, shape}})

  defp park(_element, %{"leisure" => "swimming_pool"}, _at, _reach), do: []

  defp park(element, %{"leisure" => "pitch"}, at, reach),
    do: for(shape <- greens(element, at, reach, 3, 500), do: {:park, {1, shape}})

  defp park(element, tags, at, reach) do
    for [ring | _] = shape <- greens(element, at, reach, 3, 500),
        piece <- [{:park, {0, shape}} | park_name(tags, ring, reach)],
        do: piece
  end

  defp greens(element, at, reach, tolerance, smallest) do
    for [ring | _] = shape <- shapes(element, at, tolerance),
        abs(area(ring)) >= smallest and Enum.any?(ring, &inside?(&1, reach)),
        do: shape
  end

  defp park_name(%{"name" => name, "leisure" => leisure}, ring, reach)
       when leisure != "golf_course" do
    {x, z} = middle(ring)
    wide = nearest(:math.sqrt(abs(area(ring)) / 3.14))
    if inside?({x, z}, reach), do: [{:park_name, [name, nearest(x), nearest(z), wide]}], else: []
  end

  defp park_name(_tags, _ring, _reach), do: []

  defp piers(element, at, reach) do
    for line <- lines(element, at),
        line = simplify(line, 2),
        Enum.all?(line, &inside?(&1, reach + 100)) do
      {:pier, if(closed?(line), do: {1, Enum.drop(line, -1)}, else: {0, line})}
    end
  end

  defp roads(element, tags, at, reach) do
    kind = @roads[tags["highway"]]

    for line <- lines(element, at),
        kind != 7 or trail?(tags),
        Enum.any?(line, &inside?(&1, reach + 200)),
        do: {:road, %{kind: kind, name: tags["name"], line: line}}
  end

  # Most footpaths run along a street that is already there.
  defp trail?(tags) do
    tags["highway"] == "cycleway" or (tags["name"] || "") =~ ~r/trail|bridge/i or
      tags["bridge"] != nil
  end

  defp named(%{"lat" => latitude, "lon" => longitude}, tags, at, reach) do
    spot = at.({latitude, longitude})

    if tags["name"] && inside?(spot, reach),
      do: [{:name, {tags["name"], tags["place"], spot}}],
      else: []
  end

  defp named(_way, _tags, _at, _reach), do: []

  # Neighbors follow each other, so the step from one to the next is small.
  defp pack_buildings(buildings) do
    buildings
    |> Enum.sort_by(fn {_height, _ring, {x, z}} ->
      column = floor((x + 4000) / 160)
      row = floor((z + 4000) / 160)
      {row * 1000 + if(rem(row, 2) != 0, do: 999 - column, else: column), x}
    end)
    |> Enum.map_reduce({0, 0}, fn {height, ring, _middle}, last ->
      {[height | steps(ring, last)], halves(hd(ring))}
    end)
    |> elem(0)
  end

  # Streets as a graph. The corners two or more of them share become its nodes.
  defp streets(roads, reach) do
    uses =
      for %{line: line} <- roads, {point, index} <- Enum.with_index(line), reduce: %{} do
        uses ->
          end? = index == 0 or index == length(line) - 1

          Map.update(
            uses,
            corner(point),
            if(end?, do: 2, else: 1),
            &(&1 + if(end?, do: 2, else: 1))
          )
      end

    {edges, {_ids, nodes}} =
      Enum.flat_map_reduce(roads, {%{}, []}, fn %{kind: kind, line: line}, nodes ->
        line
        |> blocks(uses)
        |> Enum.map_reduce(nodes, fn block, nodes ->
          {from, nodes} = node(hd(block), nodes)
          {to, nodes} = node(List.last(block), nodes)
          {{from, to, kind, block |> simplify(2) |> Enum.slice(1..-2//1)}, nodes}
        end)
      end)

    {Enum.reverse(nodes), edges, street_names(roads, reach)}
  end

  defp corner({x, z}), do: {nearest(x * 5), nearest(z * 5)}

  defp node(point, {ids, nodes}) do
    key = corner(point)

    case ids do
      %{^key => id} -> {id, {ids, nodes}}
      _new -> {map_size(ids), {Map.put(ids, key, map_size(ids)), [point | nodes]}}
    end
  end

  # A street, cut wherever another one meets it.
  defp blocks([first | rest], uses) do
    {blocks, _unfinished} =
      Enum.flat_map_reduce(rest, [first], fn point, block ->
        block = [point | block]

        if uses[corner(point)] >= 2,
          do: {[Enum.reverse(block)], [point]},
          else: {[], block}
      end)

    blocks
  end

  defp street_names(roads, reach) do
    named =
      for %{name: name, kind: kind, line: line} <- roads,
          name && kind in 2..5,
          {x, z} = Enum.at(line, div(length(line), 2)),
          inside?({x, z}, reach),
          do: {name, [nearest(x), nearest(z)]}

    places = Enum.group_by(named, &elem(&1, 0), &elem(&1, 1))

    for name <- named |> Enum.map(&elem(&1, 0)) |> Enum.uniq(),
        do: [name | places[name] |> Enum.take(12) |> Enum.concat()]
  end

  defp pack_edges(edges, nodes) do
    edges
    |> Enum.map_reduce(0, fn {from, to, kind, between}, before ->
      {[from - before, to - from, kind | steps(between, halves(elem(nodes, from)))], from}
    end)
    |> elem(0)
  end

  defp pack_shape(rings), do: Enum.map(rings, &steps/1)

  # ---------- an area ----------

  @doc "What one element adds to an area around `middle`."
  def area_pieces(%{"tags" => tags} = element, middle) do
    at = &meters(&1, middle)

    cond do
      tags["natural"] == "coastline" -> for line <- lines(element, at), do: {:coast, line}
      tags["natural"] == "water" -> lakes(element, at)
      tags["highway"] -> for line <- lines(element, at), do: {:road, line}
      tags["place"] == "city" -> [{:city, {tags["name"], number(tags["population"])}}]
      true -> []
    end
  end

  def area_pieces(_element, _middle), do: []

  @doc "The area `pieces` make up: its shores, big waters and highways."
  def area(pieces, {latitude, longitude}) do
    pieces = Enum.group_by(pieces, &elem(&1, 0), &elem(&1, 1))
    %{x: x, z: z} = @area_reach

    sea =
      for shape <- shore(pieces[:coast] || [], {-x, -z, x, z}, 45, 150_000),
          do: Enum.map(shape, fn ring -> Enum.map(ring, &beyond/1) end)

    # One line for both directions of a highway is enough from up here.
    roads =
      for line <- joined(pieces[:road] || [], true),
          line = simplify(line, 60),
          line_length(line) > 1500,
          do: line

    %{
      source: @source,
      center: [latitude, longitude],
      unit: @area_unit,
      water: Enum.map((pieces[:lake] || []) ++ sea, &pack_far_shape/1),
      roads: Enum.map(roads, &steps(&1, {0, 0}, 1 / @area_unit))
    }
  end

  @doc "The name of the biggest city in an area, if it has one."
  def city(pieces) do
    cities =
      for {:city, {name, population}} when is_binary(name) <- pieces, do: {population, name}

    if cities != [], do: cities |> Enum.max_by(&elem(&1, 0)) |> elem(1)
  end

  defp lakes(element, at) do
    %{x: x, z: z} = @area_reach

    for [ring | islands] <- shapes(element, at, 45),
        abs(area(ring)) >= 500_000 and Enum.any?(ring, &within?(&1, {-x, -z, x, z})) do
      {:lake, [ring | Enum.filter(islands, &(abs(area(&1)) > 150_000))]}
    end
  end

  # The sea goes on past the part that was read.
  defp beyond({x, z}) do
    {push(x, @area_reach.x, 400_000), push(z, @area_reach.z, 200_000)}
  end

  defp push(at, rim, _by) when abs(at) < rim - 1, do: at
  defp push(at, _rim, by) when at > 0, do: at + by
  defp push(at, _rim, by), do: at - by

  defp line_length(line) do
    line
    |> Enum.zip(tl(line))
    |> Enum.reduce(0.0, fn {{ax, az}, {bx, bz}}, sum ->
      sum + :math.sqrt((bx - ax) ** 2 + (bz - az) ** 2)
    end)
  end

  defp pack_far_shape(rings), do: Enum.map(rings, &steps(&1, {0, 0}, 1 / @area_unit))

  # ---------- both ----------

  defp inside?({x, z}, reach), do: :math.sqrt(x * x + z * z) < reach

  defp lines(%{"geometry" => geometry}, at), do: [line(geometry, at)]
  defp lines(_element, _at), do: []

  defp line(geometry, at),
    do: for(%{"lat" => latitude, "lon" => longitude} <- geometry, do: at.({latitude, longitude}))

  # An element as shapes, each an outer ring and the holes in it.
  defp shapes(%{"type" => "way"} = element, at, tolerance) do
    for line <- lines(element, at), ring = ring(line, tolerance), do: [ring]
  end

  defp shapes(%{"members" => members}, at, tolerance) do
    holes = rings(members, "inner", at, tolerance)

    for outer <- rings(members, "outer", at, tolerance),
        do: [outer | Enum.filter(holes, &in_ring?(outer, hd(&1)))]
  end

  defp shapes(_node, _at, _tolerance), do: []

  defp rings(members, role, at, tolerance) do
    for(
      %{"type" => "way", "geometry" => geometry} = member <- members,
      role(member) == role,
      do: line(geometry, at)
    )
    |> joined()
    |> Enum.filter(&closed?/1)
    |> Enum.map(&ring(&1, tolerance))
    |> Enum.filter(& &1)
  end

  defp role(%{"role" => role}) when role != "", do: role
  defp role(_member), do: "outer"

  # The first corner as it is, then steps.
  defp steps(points, from \\ {0, 0}, scale \\ 2) do
    points
    |> Enum.flat_map_reduce(from, fn {x, z}, {last_x, last_z} ->
      {x, z} = {nearest(x * scale), nearest(z * scale)}
      {[x - last_x, z - last_z], {x, z}}
    end)
    |> elem(0)
  end

  defp halves({x, z}), do: {nearest(x * 2), nearest(z * 2)}
end
