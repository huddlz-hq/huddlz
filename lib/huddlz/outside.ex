defmodule Huddlz.Outside do
  @moduledoc """
  Outside: paper models of the real neighborhoods where huddlz meet, and the
  people who walk around in them.

  An area holds the neighborhoods near each other. `FindNeighborhoods` makes
  the ones that are missing, from OpenStreetMap. A visitor has a character,
  can leave a wave where a huddl meets, and can say what they think of it all.
  `Usage` compares how people use Outside with how they use Discover.
  """

  use Ash.Domain, otp_app: :huddlz

  resources do
    resource Huddlz.Outside.Area do
      define :list_areas, action: :read
      define :get_area_map, action: :map, args: [:id]
      define :add_area, action: :add
    end

    resource Huddlz.Outside.Neighborhood do
      define :list_neighborhoods, action: :read
      define :get_neighborhood_map, action: :map, args: [:id]
      define :add_neighborhood, action: :add
      define :rename_neighborhood, action: :rename, args: [:name]
      define :hide_neighborhood, action: :hide
      define :show_neighborhood, action: :show
    end

    resource Huddlz.Outside.Character do
      define :dress, action: :dress, args: [:look]
      define :get_character, action: :read, get_by: [:user_id], not_found_error?: false
    end

    resource Huddlz.Outside.Wave do
      define :leave_wave, action: :leave, args: [:huddl_id, :hello]
      define :take_back_wave, action: :take_back
      define :list_my_waves, action: :mine, args: [:huddl_ids]
      define :list_waves, action: :at, args: [:huddl_ids]
    end

    resource Huddlz.Outside.Visit do
      define :mark_visit, action: :visit, args: [:page, :visitor]
      define :mark_opened, action: :open, args: [:page, :visitor]
      define :mark_rsvped, action: :rsvp, args: [:page, :visitor]
    end

    resource Huddlz.Outside.Feedback do
      define :give_feedback, action: :give, args: [:likes, {:optional, :words}]
      define :get_feedback, action: :read, get_by: [:user_id], not_found_error?: false
      define :list_feedback, action: :read
    end

    resource Huddlz.Outside.Usage do
      define :usage, action: :compare, args: [{:optional, :period}]
    end
  end
end
