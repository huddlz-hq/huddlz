defmodule Huddlz.Test.PaperTown do
  @moduledoc """
  Answers as the map server would for a small made-up town, so that no test
  downloads a map. Wherever you ask about, the town is in the middle of it:
  eight streets each way, a few houses, a lake, and a city further out.
  """

  alias Huddlz.Outside.OpenStreetMap

  @block 150

  @doc "Every map asked for in this test has a town called `name`."
  def stub(name), do: Req.Test.stub(OpenStreetMap, &answer(&1, elements(&1, name)))

  def answer(conn, elements) do
    # One element after the other, as OpenStreetMap writes them.
    written =
      Enum.map_join(
        elements,
        ",\n",
        &("{\n" <> String.slice(Jason.encode!(&1), 1..-2//1) <> "\n}")
      )

    conn
    |> Plug.Conn.put_resp_content_type("application/json")
    |> Plug.Conn.send_resp(
      200,
      ~s({\n  "version": 0.6,\n  "elements": [\n\n) <> written <> "\n\n  ]\n}\n"
    )
  end

  defp elements(conn, name) do
    %{"data" => query} = conn |> Req.Test.raw_body() |> URI.decode_query()

    [south, west, north, east] =
      Regex.run(~r/bbox:([^\]]+)/, query, capture: :all_but_first)
      |> hd()
      |> String.split(",")
      |> Enum.map(&String.to_float/1)

    middle = {(south + north) / 2, (west + east) / 2}
    if query =~ "building", do: town(middle, name), else: countryside(middle, name)
  end

  @doc "The town's elements around `middle`."
  def town(middle, name) do
    lines = Enum.map(-4..3, &(&1 * @block))

    streets =
      for at <- lines, across? <- [true, false] do
        line = Enum.map(lines, &if(across?, do: {&1, at}, else: {at, &1}))
        way(middle, line, %{"highway" => "residential", "name" => "#{at} Street"})
      end

    houses =
      for x <- lines,
          z <- Enum.take(lines, 3),
          do: way(middle, square({x + 60, z + 60}, 12), %{"building" => "yes"})

    lake = way(middle, square({900, 900}, 200), %{"natural" => "water"})
    sign = place(middle, {80, -40}, %{"place" => "town", "name" => name})

    [sign, lake] ++ houses ++ streets
  end

  defp countryside(middle, name) do
    [
      place(middle, {0, 0}, %{"place" => "city", "name" => name, "population" => "1800"}),
      way(middle, [{-20_000, 500}, {20_000, 900}], %{"highway" => "trunk"})
    ]
  end

  defp way(middle, line, tags),
    do: %{"type" => "way", "tags" => tags, "geometry" => Enum.map(line, &spot(middle, &1))}

  defp place(middle, at, tags),
    do: Map.merge(spot(middle, at), %{"type" => "node", "tags" => tags})

  defp square({x, z}, half),
    do:
      for(
        {dx, dz} <- [{-1, -1}, {1, -1}, {1, 1}, {-1, 1}, {-1, -1}],
        do: {x + dx * half, z + dz * half}
      )

  defp spot({latitude, longitude}, {x, z}) do
    %{
      "lat" => latitude - z / 110_574,
      "lon" => longitude + x / (111_320 * :math.cos(latitude * :math.pi() / 180))
    }
  end
end
