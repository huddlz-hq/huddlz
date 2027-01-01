defmodule HuddlzWeb.HuddlLive.FormHelpers do
  @moduledoc """
  Shared helpers for huddl and group create/edit forms.
  Provides huddl-type visibility and location helpers.
  """
  use Phoenix.Component

  import HuddlzWeb.Components.Input, only: [field_errors: 1]

  def update_event_type_visibility(socket, params) do
    event_type = Map.get(params, "event_type", "in_person")

    socket
    |> assign(:show_physical_location, event_type in ["in_person", "hybrid"])
    |> assign(:show_virtual_link, event_type in ["virtual", "hybrid"])
  end

  @doc "Chooses an address book location for the huddl, or none."
  def put_saved_location(socket, location) do
    form =
      AshPhoenix.Form.update_params(
        socket.assigns.form,
        &Map.put(&1, "group_location_id", location && location.id)
      )

    assign(socket, selected_location: location, form: form)
  end

  @doc """
  Puts the chosen address book location into the params. The picker renders no
  input of its own, so the key is added by hand: on save it is always present,
  and on validate only once a submit has failed, so the field counts as used
  (`Phoenix.Component.used_input?/1`) and its errors display at the right time.
  """
  def inject_saved_location_params(params, location, form, mode \\ :validate)

  def inject_saved_location_params(params, %{id: id}, _form, _mode),
    do: Map.put(params, "group_location_id", id)

  def inject_saved_location_params(params, nil, form, mode) do
    if mode == :save or form.source.submitted_once? do
      Map.put(params, "group_location_id", nil)
    else
      params
    end
  end

  @doc """
  Injects the location text into form params for group forms.
  Accepts a map with `:display_text` (from the autocomplete component).
  """
  def inject_group_location_param(params, nil), do: params

  def inject_group_location_param(params, %{
        display_text: text,
        latitude: latitude,
        longitude: longitude,
        time_zone: time_zone
      }) do
    params
    |> Map.put("location", text)
    |> Map.put("latitude", latitude)
    |> Map.put("longitude", longitude)
    |> Map.put("time_zone", time_zone)
  end

  @doc """
  Marks the group location as untouched while it is blank and nothing has
  been picked. Its value travels in a hidden input, which LiveView never
  reports as unused, so without this the "is required" error would show
  on the first change to any other field. Once the form has been submitted
  the error stays until a city is picked.
  """
  def mark_untouched_group_location(
        %{"location" => ""} = params,
        %{selected_location_data: nil, form: %{source: %{submitted_once?: false}}}
      ),
      do: Map.put(params, "_unused_location", "")

  def mark_untouched_group_location(params, _assigns), do: params

  @doc "Group errors in the words of the group forms."
  # Typing a city isn't enough: the one picked from the list brings its time zone.
  def group_error(_source, %Ash.Error.Changes.Required{field: :location}),
    do: {:location, "Pick your city from the list.", []}

  def group_error(_source, error), do: error

  @doc """
  Chooses the place the group meets around, as `LocationAutocomplete` reports
  it, or none.
  """
  def put_group_location(socket, place) do
    place = place && Map.take(place, [:display_text, :latitude, :longitude, :time_zone])

    form =
      AshPhoenix.Form.update_params(socket.assigns.form, fn params ->
        if place,
          do: inject_group_location_param(params, place),
          else: Map.put(params, "location", "")
      end)

    assign(socket, selected_location_data: place, form: form)
  end

  @doc "The city field of the group forms. `selected` is the place `put_group_location/2` chose."
  attr :form, :map, required: true
  attr :selected, :map, required: true
  attr :placeholder, :string, required: true

  def group_location_field(assigns) do
    ~H"""
    <div class="form-row">
      <label class="form-label" for="group-location-input">Location</label>
      <.live_component
        module={HuddlzWeb.Live.LocationAutocomplete}
        id="group-location"
        field={@form[:location]}
        field_name="form[location]"
        value={@form[:location].value}
        latitude={@selected && @selected.latitude}
        longitude={@selected && @selected.longitude}
        placeholder={@placeholder}
        types={["locality", "sublocality", "administrative_area_level_2"]}
      />
      <.field_errors field={@form[:location]} />
      <p class="form-help">
        Required. This city sets the group time zone and helps people find it nearby.
      </p>
    </div>
    """
  end

  @doc "Reads the address book again. The chosen place stays chosen, under the name it has now."
  def refresh_group_locations(%{assigns: %{selected_location: chosen}} = socket, group_id) do
    locations = load_group_locations(group_id, socket.assigns.current_user)
    chosen = chosen && Enum.find(locations, chosen, &(&1.id == chosen.id))
    assign(socket, group_locations: locations, selected_location: chosen)
  end

  def load_group_locations(group_id, user) do
    case Huddlz.Communities.list_group_locations(group_id, actor: user) do
      {:ok, locations} -> locations
      _ -> []
    end
  end
end
