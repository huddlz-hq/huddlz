defmodule Huddlz.Outside.OpenStreetMap do
  @moduledoc """
  Reads the map from OpenStreetMap's Overpass API: what is around a spot, and
  the shores and highways of the area it is in.

  A busy city is a big download, so one is refused past a limit, and its
  elements are read one at a time instead of all at once.
  """

  alias Huddlz.Outside.Paper

  @url "https://overpass-api.de/api/interpreter"
  @most_bytes 40_000_000

  # Lakes with more parts than this are whole seas, far bigger than any town.
  @most_shores 600

  @doc "Everything within `reach` meters of a spot, each element put through `fun`."
  def around(spot, reach, fun) do
    read(
      """
      way["building"]; relation["building"]["type"="multipolygon"];
      way["highway"~"^(motorway|trunk|primary|secondary|tertiary|residential|unclassified|living_street|pedestrian|motorway_link|trunk_link|cycleway|footway)$"]["footway"!~"sidewalk|crossing"];
      way["natural"~"^(water|coastline|beach|wetland)$"];
      relation["natural"~"^(water|beach|wetland)$"](if:count_members()<#{@most_shores});
      way["leisure"~"^(park|garden|pitch|playground|golf_course)$"]; relation["leisure"="park"];
      way["man_made"="pier"]; way["historic"="fort"]; relation["historic"="fort"];
      node["place"~"^(city|town|suburb|quarter|neighbourhood|village|hamlet)$"];
      """,
      box(spot, reach + 350, reach + 350),
      fun
    )
  end

  @doc "The shores, big waters, highways and cities of the area around a spot."
  def area(spot, fun) do
    %{x: x, z: z} = Paper.area_reach()

    read(
      """
      way["natural"="coastline"]; way["highway"~"^(motorway|trunk)$"];
      way["natural"="water"]["water"~"river|lake|lagoon|reservoir"];
      relation["natural"="water"]["water"~"river|lake|lagoon|reservoir"](if:count_members()<#{@most_shores});
      node["place"="city"];
      """,
      box(spot, x + 2000, z + 2000),
      fun
    )
  end

  defp box({latitude, longitude}, x, z) do
    north = z / 110_574
    east = x / (111_320 * :math.cos(latitude * :math.pi() / 180))

    Enum.map_join(
      [latitude - north, longitude - east, latitude + north, longitude + east],
      ",",
      &:erlang.float_to_binary(&1, decimals: 5)
    )
  end

  defp read(wanted, box, fun) do
    query = "[out:json][timeout:170][bbox:#{box}];(#{wanted});out geom;"

    [
      url: @url,
      form: [data: query],
      headers: [user_agent: "paper-neighborhoods/1.0"],
      receive_timeout: :timer.seconds(180),
      retry: false,
      decode_body: false,
      into: &collect/2
    ]
    |> Keyword.merge(Application.get_env(:huddlz, :open_street_map_req_options, []))
    |> Req.post()
    |> case do
      {:ok, %{status: 200, private: %{too_big: true}}} -> {:error, :too_big}
      {:ok, %{status: 200, body: body}} -> body |> IO.iodata_to_binary() |> elements(fun)
      {:ok, %{status: status}} -> {:error, {:status, status}}
      {:error, reason} -> {:error, reason}
    end
  end

  defp collect({:data, data}, {request, response}) do
    size = Req.Response.get_private(response, :size, 0) + byte_size(data)

    if size > @most_bytes do
      {:halt, {request, Req.Response.put_private(response, :too_big, true)}}
    else
      response = Req.Response.put_private(response, :size, size)
      {:cont, {request, %{response | body: [response.body | data]}}}
    end
  end

  # Overpass writes one element after the other, each starting and ending on a
  # line of its own. It answers 200 even when it gave up halfway, and says so
  # at the end.
  defp elements(body, fun) do
    with [_, rest] <- :binary.split(body, ~s("elements": [)),
         [all, ending] <- split_last(rest, "\n  ]"),
         false <- ending =~ "remark" do
      {:ok,
       all
       |> String.trim()
       |> String.trim_leading("{")
       |> String.trim_trailing("}")
       |> :binary.split("\n},\n{\n", [:global])
       |> Enum.reject(&(&1 == ""))
       |> Enum.flat_map(&fun.(Jason.decode!("{" <> &1 <> "}")))}
    else
      _unfinished -> {:error, :unfinished}
    end
  end

  defp split_last(text, pattern) do
    case :binary.matches(text, pattern) do
      [] ->
        nil

      matches ->
        {at, length} = List.last(matches)
        [binary_part(text, 0, at), binary_part(text, at + length, byte_size(text) - at - length)]
    end
  end
end
