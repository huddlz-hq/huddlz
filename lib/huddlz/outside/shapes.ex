defmodule Huddlz.Outside.Shapes do
  @moduledoc """
  Lines and rings in meters, for turning OpenStreetMap into paper.

  A point is `{x, z}`, with x to the east and z to the south. A ring is a list
  of corners whose last one is not the first again.
  """

  @doc "The area a ring covers, negative when it was drawn the other way round."
  def area(ring) do
    ring
    |> sides()
    |> Enum.reduce(0.0, fn {{ax, az}, {bx, bz}}, sum -> sum + (ax + bx) * (az - bz) end)
    |> Kernel./(2)
  end

  def same?({ax, az}, {bx, bz}), do: abs(ax - bx) < 0.05 and abs(az - bz) < 0.05

  def in_ring?(ring, {x, z}) do
    ring
    |> sides()
    |> Enum.reduce(false, fn {{bx, bz}, {ax, az}}, inside? ->
      if az > z != bz > z and x < (bx - ax) * (z - az) / (bz - az) + ax,
        do: not inside?,
        else: inside?
    end)
  end

  def middle(ring) do
    count = length(ring)
    {x, z} = Enum.reduce(ring, {0.0, 0.0}, fn {x, z}, {sx, sz} -> {sx + x, sz + z} end)
    {x / count, z / count}
  end

  # Every side as {corner before, corner}, the closing one first.
  defp sides(ring), do: Enum.zip([List.last(ring) | ring], ring)

  @doc "The fewest corners that stay within `tolerance` of the line (Douglas-Peucker)."
  def simplify(points, _tolerance) when length(points) < 3, do: points

  def simplify(points, tolerance) do
    corners = List.to_tuple(points)
    last = tuple_size(corners) - 1

    [0 | between(corners, 0, last, tolerance, [last])]
    |> Enum.map(&elem(corners, &1))
  end

  # The corners to keep after `from` up to `to`, in front of `rest`.
  defp between(corners, from, to, tolerance, rest) do
    case farthest(corners, from, to) do
      {far, corner} when far > tolerance ->
        between(corners, from, corner, tolerance, [
          corner | between(corners, corner, to, tolerance, rest)
        ])

      _close_enough ->
        rest
    end
  end

  defp farthest(_corners, from, to) when to - from < 2, do: {0.0, nil}

  defp farthest(corners, from, to) do
    {ax, az} = elem(corners, from)
    {bx, bz} = elem(corners, to)
    length = :math.sqrt((bx - ax) ** 2 + (bz - az) ** 2)

    Enum.reduce((from + 1)..(to - 1), {0.0, nil}, fn corner, {far, _} = best ->
      {x, z} = elem(corners, corner)

      distance =
        if length < 0.01,
          do: :math.sqrt((x - ax) ** 2 + (z - az) ** 2),
          else: abs((bx - ax) * (az - z) - (ax - x) * (bz - az)) / length

      if distance > far, do: {distance, corner}, else: best
    end)
  end

  @doc "A simpler ring, or nil when too little of it is left."
  def ring(points, tolerance) do
    points = if closed?(points), do: Enum.drop(points, -1), else: points
    if length(points) >= 3, do: simpler_ring(points, tolerance)
  end

  # Opened at its farthest corner, so that simplifying keeps it whole.
  defp simpler_ring([{x, z} = first | _] = points, tolerance) do
    {_far, corner} =
      points
      |> Enum.with_index()
      |> Enum.reduce({0.0, 0}, fn {{px, pz}, index}, {far, _} = best ->
        distance = :math.sqrt((px - x) ** 2 + (pz - z) ** 2)
        if distance > far, do: {distance, index}, else: best
      end)

    there = points |> Enum.take(corner + 1) |> simplify(tolerance) |> Enum.drop(-1)
    back = (Enum.drop(points, corner) ++ [first]) |> simplify(tolerance) |> Enum.drop(-1)
    ring = there ++ back

    if length(ring) >= 3, do: ring
  end

  def closed?([_, _ | _] = points), do: same?(hd(points), List.last(points))
  def closed?(_points), do: false

  @doc """
  Pieces laid end to end, as the lines they make up. `one_way?` keeps the
  direction each was drawn in.
  """
  def joined(pieces, one_way? \\ false) do
    pieces = for {[_, _ | _] = piece, index} <- Enum.with_index(pieces), do: {index, piece}

    loose = %{
      pieces: Map.new(pieces),
      starts: Enum.group_by(pieces, fn {_, piece} -> key(hd(piece)) end, &elem(&1, 0)),
      ends: Enum.group_by(pieces, fn {_, piece} -> key(List.last(piece)) end, &elem(&1, 0))
    }

    {lines, _loose} =
      Enum.flat_map_reduce(pieces, loose, fn {index, _piece}, loose ->
        case take(loose, index) do
          {nil, loose} ->
            {[], loose}

          {piece, loose} ->
            {line, loose} = grow(piece, loose, one_way?)
            {[line], loose}
        end
      end)

    lines
  end

  defp grow(line, loose, one_way?) do
    first = key(hd(line))
    last = key(List.last(line))

    cond do
      first == last ->
        {line, loose}

      index = next(loose, :starts, last) ->
        {piece, loose} = take(loose, index)
        grow(line ++ tl(piece), loose, one_way?)

      index = not one_way? && next(loose, :ends, last) ->
        {piece, loose} = take(loose, index)
        grow(line ++ tl(Enum.reverse(piece)), loose, one_way?)

      index = one_way? && next(loose, :ends, first) ->
        {piece, loose} = take(loose, index)
        grow(piece ++ tl(line), loose, one_way?)

      true ->
        {line, loose}
    end
  end

  defp take(loose, index) do
    {piece, pieces} = Map.pop(loose.pieces, index)
    {piece, %{loose | pieces: pieces}}
  end

  defp next(loose, side, key),
    do: loose |> Map.fetch!(side) |> Map.get(key, []) |> Enum.find(&is_map_key(loose.pieces, &1))

  defp key({x, z}), do: {nearest(x * 4), nearest(z * 4)}

  @doc """
  Water from coastlines, as polygons of an outer ring and its islands.

  OpenStreetMap draws coastlines with land on the left and water on the right,
  so they are cut to the box, and each is closed along its rim.
  """
  def shore(coastlines, {x0, z0, x1, z1} = box, tolerance, smallest) do
    {whole, parts} =
      coastlines
      |> joined(true)
      |> Enum.split_with(fn line -> closed?(line) and Enum.all?(line, &within?(&1, box)) end)

    open =
      parts
      |> Enum.flat_map(&pieces(&1, box))
      |> Enum.reject(&match?([_], &1))
      |> Enum.map(&%{line: &1, from: along(hd(&1), box), to: along(List.last(&1), box)})

    rim = %{
      length: 2 * (x1 - x0 + z1 - z0),
      corners: [
        {x1 - x0, {x1, z0}},
        {x1 - x0 + z1 - z0, {x1, z1}},
        {2 * (x1 - x0) + z1 - z0, {x0, z1}},
        {2 * (x1 - x0 + z1 - z0), {x0, z0}}
      ]
    }

    islands = tidy(whole, tolerance, smallest)

    for sea <- open |> Enum.reverse() |> seas(rim) |> tidy(tolerance, smallest) do
      [sea | Enum.filter(islands, &in_ring?(sea, hd(&1)))]
    end
  end

  def within?({x, z}, {x0, z0, x1, z1}), do: x > x0 and x < x1 and z > z0 and z < z1

  defp tidy(rings, tolerance, smallest) do
    rings
    |> Enum.map(&ring(&1, tolerance))
    |> Enum.filter(&(&1 && abs(area(&1)) > smallest))
  end

  # The parts of a line that are in the box.
  defp pieces(line, box) do
    {pieces, _open?} =
      line
      |> Enum.zip(tl(line))
      |> Enum.reduce({[], false}, fn {a, b}, {pieces, open?} ->
        case {cut(a, b, box), pieces} do
          {nil, _} -> {pieces, false}
          {{_, to}, [piece | rest]} when open? -> {[[to | piece] | rest], within?(b, box)}
          {{from, to}, _} -> {[[to, from] | pieces], within?(b, box)}
        end
      end)

    pieces = pieces |> Enum.reverse() |> Enum.map(&Enum.reverse/1)

    # A ring that started inside the box is one piece, not two.
    if length(pieces) > 1 and closed?(line) and within?(hd(line), box) do
      {[tail], [first | rest]} = {Enum.take(pieces, -1), Enum.drop(pieces, -1)}
      [tail ++ tl(first) | rest]
    else
      pieces
    end
  end

  # The part of a to b that is in the box (Liang-Barsky).
  defp cut({ax, az}, {bx, bz}, {x0, z0, x1, z1}) do
    dx = bx - ax
    dz = bz - az

    [{-dx, ax - x0}, {dx, x1 - ax}, {-dz, az - z0}, {dz, z1 - az}]
    |> Enum.reduce_while({0.0, 1.0}, fn
      {p, q}, _ when p == 0 and q < 0 -> {:halt, nil}
      {p, _}, span when p == 0 -> {:cont, span}
      {p, q}, {from, to} when p < 0 -> {:cont, {max(from, q / p), to}}
      {p, q}, {from, to} -> {:cont, {from, min(to, q / p)}}
    end)
    |> case do
      {from, to} when from < to ->
        {{ax + dx * from, az + dz * from}, {ax + dx * to, az + dz * to}}

      _outside ->
        nil
    end
  end

  # How far along the rim a point is, going around with the water.
  defp along({x, z}, {x0, z0, x1, z1}) do
    width = x1 - x0
    height = z1 - z0

    [
      {abs(z - z0), x - x0},
      {abs(x - x1), width + z - z0},
      {abs(z - z1), width + height + x1 - x},
      {abs(x - x0), 2 * width + height + z1 - z}
    ]
    |> Enum.min_by(&elem(&1, 0))
    |> elem(1)
  end

  # z points south here, so with the water on the right the rim runs clockwise
  # as seen from above.
  defp seas([], _rim), do: []

  defp seas([first | open], rim) do
    {sea, open} = around(first, first.to, [first.line], open, rim)
    [sea | seas(open, rim)]
  end

  defp around(first, at, lines, open, rim) do
    gap = fn from -> :math.fmod(from - at + rim.length, rim.length) end
    next = Enum.min_by([first | Enum.reverse(open)], &gap.(&1.from))
    reach = gap.(next.from)

    corners =
      rim.corners
      |> Enum.map(fn {at, corner} -> {gap.(at), corner} end)
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.filter(&(elem(&1, 0) < reach))
      |> Enum.map(&elem(&1, 1))

    if next == first do
      {[corners | lines] |> Enum.reverse() |> Enum.concat(), open}
    else
      around(first, next.to, [next.line, corners | lines], List.delete(open, next), rim)
    end
  end

  @doc "To the nearest whole number, and up from the middle on both sides of zero."
  def nearest(number), do: floor(number + 0.5)
end
