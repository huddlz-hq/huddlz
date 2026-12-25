defmodule Huddlz.Communities.Huddl.Calculations.DistanceMiles do
  @moduledoc """
  Miles from the place being searched to a huddl's location.

  The place comes from the search itself (`search_latitude` and
  `search_longitude`), so sorting by distance needs nothing more than the
  search already has. It is `nil` outside a search near a place, and for
  virtual huddlz, which are no distance from anyone.
  """
  use Ash.Resource.Calculation

  @impl true
  def expression(_opts, %{source_context: %{search_origin: {latitude, longitude}}}) do
    expr(
      if has_readable_group and event_type != :virtual do
        fragment(
          "ST_Distance(ST_SetSRID(ST_MakePoint(?, ?), 4326)::geography, ST_SetSRID(ST_MakePoint(?, ?), 4326)::geography) / 1609.344",
          longitude,
          latitude,
          ^longitude,
          ^latitude
        )
      end
    )
  end

  def expression(_opts, _context), do: expr(nil)
end
