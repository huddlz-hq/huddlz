defmodule Huddlz.Communities.Huddl.Changes.ClearUnusedLocationFields do
  @moduledoc """
  Clears the location field that doesn't apply to the huddl's event type:
  virtual huddlz carry no physical_location, in-person huddlz carry no
  virtual_link. Hybrid huddlz keep both.

  Only acts on create, when event_type is being set, or when an address book
  location is being set — an unrelated update (e.g. a title edit) must not
  touch stored location data, re-trigger geocoding, or notify attendees of a
  location change. An online huddl never keeps an address book location, so
  one named on it is dropped rather than stored unchecked.

  Runs before geocoding so a cleared physical_location is never geocoded.
  """
  use Ash.Resource.Change

  def change(changeset, _opts, _context) do
    if changeset.action_type == :create or
         Ash.Changeset.changing_attribute?(changeset, :event_type) or
         Ash.Changeset.changing_attribute?(changeset, :group_location_id) do
      clear_unused_field(changeset)
    else
      changeset
    end
  end

  defp clear_unused_field(changeset) do
    case Ash.Changeset.get_attribute(changeset, :event_type) do
      :virtual ->
        changeset
        |> Ash.Changeset.force_change_attribute(:physical_location, nil)
        |> Ash.Changeset.force_change_attribute(:place_id, nil)
        |> Ash.Changeset.force_change_attribute(:group_location_id, nil)

      :in_person ->
        Ash.Changeset.force_change_attribute(changeset, :virtual_link, nil)

      _ ->
        changeset
    end
  end
end
