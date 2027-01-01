defmodule Huddlz.Outside.PaperTest do
  @moduledoc "The geometry behind the maps, on shapes small enough to check by hand."
  use ExUnit.Case, async: true

  alias Huddlz.Outside.Paper
  alias Huddlz.Outside.Shapes

  @box {-100, -100, 100, 100}

  test "a line keeps only the corners that matter" do
    assert [{0, 0}, {50, 40}, {100, 0}] =
             Shapes.simplify([{0, 0}, {25, 20.4}, {50, 40}, {75, 19.5}, {100, 0}], 2)
  end

  test "pieces of a shore that touch become one line" do
    assert [line] = Shapes.joined([[{10, 0}, {20, 0}], [{0, 0}, {10, 0}]], true)
    assert line == [{0, 0}, {10, 0}, {20, 0}]
  end

  # OpenStreetMap draws a coast with the land on the left and the sea on the right.
  test "the sea is on the right of the coast" do
    north = [{0, 150}, {0, -150}]
    assert [[sea]] = Shapes.shore([north], @box, 1, 10)
    assert Shapes.in_ring?(sea, {50, 0})
    refute Shapes.in_ring?(sea, {-50, 0})

    assert [[sea]] = Shapes.shore([Enum.reverse(north)], @box, 1, 10)
    assert Shapes.in_ring?(sea, {-50, 0})
  end

  test "an island is land in the sea around it" do
    coast = [{80, 150}, {80, -150}]
    island = [{-20, -20}, {-20, 20}, {20, 20}, {20, -20}, {-20, -20}]
    assert [[sea | islands]] = Shapes.shore([Enum.reverse(coast), island], @box, 1, 10)
    assert Shapes.in_ring?(sea, {0, 0})
    assert [island] = islands
    assert Shapes.in_ring?(island, {0, 0})
  end

  test "a town's name comes before a smaller place, and a street is the last resort" do
    street = {:road, %{kind: 5, name: "Main Street", line: [{0, 0}, {9, 0}]}}
    place = fn name, size, at -> {:name, {name, size, at}} end

    assert ["Uptown", "Oldtown", "The Grove", "Main Street"] =
             Paper.names([
               street,
               place.("The Grove", "neighbourhood", {5, 0}),
               place.("Oldtown", "suburb", {900, 0}),
               place.("Uptown", "town", {300, 0}),
               place.("Ocean Condominiums", "neighbourhood", {1, 0})
             ])
  end
end
