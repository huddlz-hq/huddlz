defmodule HuddlzWeb.Live.SavedLocationPicker do
  @moduledoc """
  A LiveComponent for picking from saved group locations.

  Provides a searchable dropdown of saved locations and an "Add new address" link.
  Notifies the parent with `{:saved_location_selected, id, %GroupLocation{}}`.
  """
  use HuddlzWeb, :live_component

  alias HuddlzWeb.Components.Input
  alias Phoenix.HTML.FormField

  def mount(socket) do
    {:ok,
     assign(socket,
       search_text: "",
       filtered_locations: [],
       show_dropdown: false,
       group_locations: [],
       selected_location: nil,
       previous_location: nil,
       initialized: false
     )}
  end

  def update(assigns, socket) do
    selected = assigns.selected_location
    socket = assign(socket, Map.delete(assigns, :selected_location))

    cond do
      !socket.assigns.initialized ->
        {:ok,
         assign(socket,
           selected_location: selected,
           filtered_locations: assigns.group_locations,
           initialized: true
         )}

      # Parent assigns are canonical. If the parent swaps to a fresh selection
      # (e.g., after the "Add new address" modal saves), drop any stashed
      # `previous_location` so the dismiss handler can't quietly restore the
      # pre-edit pick on the next click-away.
      selected != socket.assigns.selected_location ->
        {:ok, assign(socket, selected_location: selected, previous_location: nil)}

      true ->
        {:ok, socket}
    end
  end

  attr :id, :string, required: true
  attr :group_locations, :list, required: true
  attr :selected_location, :any, default: nil
  attr :new_location_path, :string, required: true
  attr :field, FormField, required: true

  def render(assigns) do
    error_ids = Input.field_error_ids(assigns.field)

    assigns =
      assigns
      |> assign(:field_invalid?, error_ids != [])
      |> assign(:field_describedby, Enum.join(error_ids, " "))

    ~H"""
    <div
      id={@id}
      class="form-row filter-location-wrap"
      phx-click-away="dismiss"
      phx-target={@myself}
    >
      <label class="form-label" for={"#{@id}-input"}>Physical Location</label>

      <%= if @selected_location do %>
        <div class="location-display" data-testid="saved-location-selected">
          <div class="location-current">
            <.stroke_icon name="pin" size="16" aria-hidden="true" />
            <div class="location-text" data-testid="saved-location-display">
              <div>{@selected_location.name || @selected_location.address}</div>
              <div :if={@selected_location.name} class="location-address" phx-no-format>{@selected_location.address}</div>
            </div>
          </div>
          <div class="location-actions">
            <button
              type="button"
              class="btn-secondary"
              phx-click="edit"
              phx-target={@myself}
              data-testid="saved-location-change"
            >
              Change address…
            </button>
            <.link patch={@new_location_path} class="btn-secondary">
              Add new address
            </.link>
          </div>
        </div>
      <% else %>
        <div class="location-control">
          <input
            type="text"
            id={"#{@id}-input"}
            class="form-input"
            value={@search_text}
            placeholder={
              if @group_locations == [],
                do: "No saved locations yet — add one below",
                else: "Search saved locations..."
            }
            phx-change="search"
            phx-target={@myself}
            phx-debounce="100"
            phx-focus="show_dropdown"
            name={"#{@id}_search"}
            autocomplete="off"
            data-testid="saved-location-input"
            role="combobox"
            aria-expanded={to_string(@show_dropdown && @filtered_locations != [])}
            aria-controls={"#{@id}-listbox"}
            aria-invalid={@field_invalid? && "true"}
            aria-describedby={@field_describedby}
            disabled={@group_locations == []}
          />
          <button
            :if={@previous_location}
            type="button"
            class="form-clear"
            phx-click="cancel_edit"
            phx-target={@myself}
            aria-label="Cancel"
          >
            ×
          </button>
        </div>

        <div
          :if={@show_dropdown && @filtered_locations != []}
          id={"#{@id}-listbox"}
          role="listbox"
          class="filter-location-listbox"
          style="min-width: 100%"
        >
          <button
            :for={loc <- @filtered_locations}
            type="button"
            phx-click="select"
            phx-value-id={loc.id}
            phx-target={@myself}
            class="filter-location-option"
          >
            <span class="opt-main">{loc.name || loc.address}</span>
            <span :if={loc.name} class="opt-secondary">{loc.address}</span>
          </button>
        </div>

        <p
          :if={
            @show_dropdown && @filtered_locations == [] && @search_text != "" &&
              @group_locations != []
          }
          class="filter-location-listbox empty"
          style="min-width: 100%"
        >
          No matching locations found
        </p>

        <.link patch={@new_location_path} class="btn-secondary saved-location-add">
          Add new address
        </.link>
      <% end %>
      <.field_errors field={@field} />
    </div>
    """
  end

  def handle_event("search", params, socket) do
    text = params[socket.assigns.id <> "_search"] || ""
    filtered = filter_locations(socket.assigns.group_locations, text)

    {:noreply,
     assign(socket,
       search_text: text,
       filtered_locations: filtered,
       show_dropdown: true
     )}
  end

  def handle_event("show_dropdown", _params, socket) do
    filtered = filter_locations(socket.assigns.group_locations, socket.assigns.search_text)
    {:noreply, assign(socket, show_dropdown: true, filtered_locations: filtered)}
  end

  def handle_event("select", %{"id" => id}, socket),
    do: {:noreply, pick(socket, Enum.find(socket.assigns.group_locations, &(&1.id == id)))}

  def handle_event("edit", _params, socket) do
    {:noreply,
     assign(socket,
       previous_location: socket.assigns.selected_location,
       selected_location: nil,
       search_text: "",
       filtered_locations: socket.assigns.group_locations,
       show_dropdown: true
     )}
  end

  def handle_event("cancel_edit", _params, socket),
    do: {:noreply, pick(socket, socket.assigns.previous_location)}

  # Clicking away restores the previous selection.
  def handle_event("dismiss", _params, socket) do
    {:noreply, socket |> pick(socket.assigns.previous_location) |> assign(show_dropdown: false)}
  end

  defp pick(socket, nil), do: socket

  defp pick(socket, location) do
    send(self(), {:saved_location_selected, socket.assigns.id, location})

    assign(socket,
      selected_location: location,
      previous_location: nil,
      show_dropdown: false,
      search_text: ""
    )
  end

  defp filter_locations(locations, ""), do: locations

  defp filter_locations(locations, text) do
    text_down = String.downcase(text)

    Enum.filter(locations, fn loc ->
      (loc.name && String.contains?(String.downcase(loc.name), text_down)) ||
        String.contains?(String.downcase(loc.address), text_down)
    end)
  end
end
