defmodule HuddlzWeb.Live.LocationAutocomplete do
  @moduledoc """
  A reusable stateful LiveComponent for location autocomplete.

  Uses a two-state UI pattern:
  - **Searching**: Text input visible, user types, suggestions dropdown appears
  - **Selected**: Static display of selected location with edit/clear buttons

  Manages all autocomplete state internally and notifies the parent via messages:
  - `{:location_selected, id, %{place_id, display_text, main_text, formatted_address, types, latitude, longitude}}`
  - `{:location_cleared, id}`
  - `{:location_pending, id}`, only with `notify_pending`: a place was picked and
    its coordinates are still on the way. `:location_selected` follows, or
    `:location_cleared` when the lookup fails. With `notify_pending`, reopening
    a pick to edit it also sends `:location_cleared`.

  With `notify_target`, sends a `location_selection: {action, payload}` update
  to that LiveComponent instead. Existing message-based callers need no target.
  """
  use HuddlzWeb, :live_component

  alias HuddlzWeb.Components.Input
  alias Phoenix.HTML.FormField

  attr :id, :string, required: true
  attr :field, FormField, default: nil, doc: "parent form field whose errors describe the picker"
  attr :field_name, :string, default: nil
  attr :value, :string, default: nil
  attr :latitude, :float, default: nil
  attr :longitude, :float, default: nil
  attr :placeholder, :string, default: "Search for a city..."
  attr :types, :list, default: ["locality"]
  attr :location_bias, :map, default: nil
  attr :notify_target, :any, default: nil
  attr :notify_pending, :boolean, default: false

  attr :variant, :atom,
    values: [:filter_pill, :form],
    default: :form,
    doc:
      "render style — `:filter_pill` mounts inside the v3 `.filter-location` chrome; " <>
        "`:form` renders the panel-style `.location-display` block used on `/profile`"

  def mount(socket) do
    {:ok,
     socket
     |> assign(
       # Configuration defaults (overridden by parent via update/2)
       field: nil,
       field_name: nil,
       placeholder: "Search for a city...",
       types: ["locality"],
       location_bias: nil,
       notify_target: nil,
       notify_pending: false,
       variant: :form,
       loading: false,
       initialized: false
     )
     |> assign_blank()}
  end

  defp assign_blank(socket) do
    assign(socket,
      search_text: "",
      suggestions: [],
      show_suggestions: false,
      suggestion_index: -1,
      error: nil,
      session_token: Ecto.UUID.generate(),
      selected: false,
      selected_text: nil,
      selected_place_id: nil,
      selected_main_text: nil
    )
  end

  def update(assigns, socket) do
    value = assigns[:value]
    socket = assign(socket, Map.drop(assigns, [:value, :latitude, :longitude]))

    cond do
      socket.assigns.initialized && is_nil(value) && socket.assigns.selected ->
        {:ok, reset_state(socket)}

      socket.assigns.initialized || value in [nil, ""] ->
        {:ok, assign(socket, initialized: true)}

      assigns[:latitude] && assigns[:longitude] ->
        {:ok, assign(socket, selected: true, selected_text: value, initialized: true)}

      true ->
        {:ok, assign(socket, search_text: value, initialized: true)}
    end
  end

  def render(assigns) do
    assigns =
      assigns
      |> assign(:field_error_ids, picker_error_ids(assigns.field))
      |> assign(:list_style, if(assigns.variant == :form, do: "min-width: 100%"))

    ~H"""
    <div
      id={@id}
      class="filter-location-wrap"
      phx-click-away="dismiss"
      phx-target={@myself}
      phx-hook="LocationAutocomplete"
      data-has-highlight={to_string(@suggestion_index >= 0)}
    >
      <%= cond do %>
        <% @variant == :filter_pill -> %>
          <form class="filter-location" phx-submit="search_now" phx-target={@myself}>
            <.stroke_icon name="pin" size="14" aria-hidden="true" />

            <%= if @selected do %>
              <input :if={@field_name} type="hidden" name={@field_name} value={@selected_text} />
              <input
                type="text"
                class="filter-location-input"
                value={@selected_text}
                phx-click="edit"
                phx-target={@myself}
                readonly
                data-testid="location-display"
                aria-label="Edit location"
              />
              <button
                type="button"
                class="filter-location-clear"
                phx-click="clear"
                phx-target={@myself}
                aria-label="Clear location"
              >
                ×
              </button>
            <% else %>
              <input :if={@field_name} type="hidden" name={@field_name} value={@search_text} />
              <input
                type="text"
                id={"#{@id}-input"}
                class="filter-location-input"
                value={@search_text}
                placeholder={@placeholder}
                phx-change="search_input"
                phx-target={@myself}
                phx-debounce="300"
                phx-keydown="keydown"
                name={"#{@id}_search"}
                autocomplete="off"
                autocorrect="off"
                autocapitalize="off"
                spellcheck="false"
                data-testid="location-input"
                role="combobox"
                aria-expanded={to_string(@show_suggestions && @suggestions != [])}
                aria-autocomplete="list"
                aria-controls={"#{@id}-listbox"}
                aria-activedescendant={@suggestion_index >= 0 && "#{@id}-option-#{@suggestion_index}"}
              />
              <button
                :if={@search_text != ""}
                type="button"
                class="filter-location-clear"
                phx-click="clear"
                phx-target={@myself}
                aria-label="Clear location"
              >
                ×
              </button>
            <% end %>
          </form>
        <% @selected -> %>
          <input :if={@field_name} type="hidden" name={@field_name} value={@selected_text} />
          <div class="location-display" data-testid="location-selected">
            <div class="location-current">
              <.icon name="hero-map-pin" class="size-4" />
              <span data-testid="location-display">{@selected_text}</span>
            </div>
            <div class="location-actions">
              <button
                type="button"
                class="btn-secondary"
                phx-click="edit"
                phx-target={@myself}
              >
                Change location…
              </button>
              <button
                type="button"
                class="btn-secondary muted-btn"
                phx-click="clear"
                phx-target={@myself}
              >
                Clear
              </button>
            </div>
          </div>
        <% true -> %>
          <div class="location-control">
            <input :if={@field_name} type="hidden" name={@field_name} value={@search_text} />
            <input
              type="text"
              id={"#{@id}-input"}
              class="form-input"
              value={@search_text}
              placeholder={@placeholder}
              phx-change="search_input"
              phx-target={@myself}
              phx-debounce="300"
              phx-keydown="keydown"
              name={"#{@id}_search"}
              autocomplete="off"
              autocorrect="off"
              autocapitalize="off"
              spellcheck="false"
              data-testid="location-input"
              role="combobox"
              aria-expanded={to_string(@show_suggestions && @suggestions != [])}
              aria-autocomplete="list"
              aria-controls={"#{@id}-listbox"}
              aria-activedescendant={@suggestion_index >= 0 && "#{@id}-option-#{@suggestion_index}"}
              aria-invalid={@field_error_ids != [] && "true"}
              aria-describedby={Enum.join(@field_error_ids, " ")}
            />
            <button
              :if={@search_text != "" && !@loading}
              type="button"
              class="form-clear"
              phx-click="clear"
              phx-target={@myself}
              aria-label="Clear location"
            >
              ×
            </button>
          </div>
      <% end %>

      <%= if !@selected do %>
        <.suggestion_loading :if={@loading && @suggestions == []} id={@id} style={@list_style} />

        <div
          :if={@show_suggestions && @suggestions != []}
          id={"#{@id}-listbox"}
          role="listbox"
          class={["filter-location-listbox", @loading && "is-stale"]}
          style={@list_style}
        >
          <button
            :for={{s, idx} <- Enum.with_index(@suggestions)}
            type="button"
            id={"#{@id}-option-#{idx}"}
            role="option"
            aria-selected={to_string(idx == @suggestion_index)}
            phx-click="select"
            phx-value-place-id={s.place_id}
            phx-value-display-text={s.display_text}
            phx-value-main-text={s.main_text}
            phx-target={@myself}
            class={["filter-location-option", idx == @suggestion_index && "is-active"]}
          >
            <span class="opt-main">{s.main_text}</span>
            <span class="opt-secondary">{s.secondary_text}</span>
          </button>
        </div>

        <p
          :if={@show_suggestions && @suggestions == [] && !@loading}
          class="filter-location-listbox empty"
          style={@list_style}
        >
          No locations found
        </p>
      <% end %>

      <p :if={@error} class={if @variant == :form, do: "form-error", else: "filter-location-error"}>
        {@error}
      </p>
    </div>
    """
  end

  defp picker_error_ids(nil), do: []
  defp picker_error_ids(%FormField{} = field), do: Input.field_error_ids(field)

  # Placeholder rows shown while a place search is in flight and there is no
  # earlier list to keep on screen. Held back by the stylesheet for the
  # loading delay so a fast answer never flashes it.
  attr :id, :string, required: true
  attr :style, :string, default: nil

  defp suggestion_loading(assigns) do
    ~H"""
    <div
      id={"#{@id}-searching"}
      class="filter-location-listbox is-searching"
      role="status"
      aria-busy="true"
      aria-label="Searching places"
      style={@style}
    >
      <div :for={width <- [70, 55, 80]} class="filter-location-option is-skeleton" aria-hidden="true">
        <span class="skel skel-line" style={"--w: #{width}%"}></span>
        <span class="skel skel-line skel-secondary"></span>
      </div>
    </div>
    """
  end

  # -- Events --

  def handle_event("search_input", params, socket) do
    # phx-change on an input sends the value under the input's name attribute
    text = params[socket.assigns.id <> "_search"] || ""

    socket =
      socket
      |> assign(search_text: text, error: nil)
      |> maybe_autocomplete(text)

    {:noreply, socket}
  end

  # Enter asks for places without waiting for the typing to settle.
  def handle_event("search_now", params, socket) do
    if socket.assigns.selected or
         params[socket.assigns.id <> "_search"] == socket.assigns.search_text,
       do: {:noreply, socket},
       else: handle_event("search_input", params, socket)
  end

  def handle_event(
        "select",
        %{"place-id" => place_id, "display-text" => display_text, "main-text" => main_text},
        socket
      ) do
    {:noreply, select_suggestion(socket, place_id, display_text, main_text)}
  end

  # Reopening the pick to edit it abandons it, whether or not its lookup has
  # finished. A parent tracking pending picks hears that, so it neither waits
  # for a cancelled lookup nor keeps a place the picker no longer shows.
  def handle_event("edit", _params, socket) do
    if socket.assigns.notify_pending, do: notify_parent(socket, :cleared, nil)

    {:noreply,
     socket
     |> cancel_async(:place_details)
     |> assign(
       selected: false,
       search_text: socket.assigns.selected_text || "",
       suggestions: [],
       show_suggestions: false,
       suggestion_index: -1
     )}
  end

  def handle_event("clear", _params, socket) do
    notify_parent(socket, :cleared, nil)

    {:noreply, reset_state(socket)}
  end

  def handle_event("dismiss", _params, socket) do
    {:noreply, assign(socket, show_suggestions: false, suggestion_index: -1)}
  end

  def handle_event("keydown", %{"key" => "ArrowDown"}, socket) do
    max_idx = length(socket.assigns.suggestions) - 1
    idx = min(socket.assigns.suggestion_index + 1, max_idx)
    # Opens a list that was closed with Escape.
    open? = socket.assigns.show_suggestions or idx >= 0
    {:noreply, assign(socket, suggestion_index: idx, show_suggestions: open?)}
  end

  def handle_event("keydown", %{"key" => "ArrowUp"}, socket) do
    idx = max(socket.assigns.suggestion_index - 1, -1)
    {:noreply, assign(socket, suggestion_index: idx)}
  end

  def handle_event("keydown", %{"key" => "Escape"}, socket) do
    {:noreply, assign(socket, show_suggestions: false, suggestion_index: -1)}
  end

  def handle_event("keydown", %{"key" => "Enter"}, socket) do
    {:noreply, try_select_highlighted(socket)}
  end

  def handle_event("keydown", _params, socket) do
    {:noreply, socket}
  end

  # -- Async handlers --

  def handle_async(:autocomplete, {:ok, {:ok, suggestions}}, socket) do
    {:noreply,
     assign(socket,
       suggestions: suggestions,
       show_suggestions: true,
       loading: false,
       error: nil,
       suggestion_index: -1
     )}
  end

  def handle_async(:autocomplete, {:ok, {:error, reason}}, socket) do
    {:noreply,
     assign(socket,
       suggestions: [],
       show_suggestions: false,
       loading: false,
       error: Huddlz.Places.error_message(reason)
     )}
  end

  def handle_async(:autocomplete, {:exit, _reason}, socket) do
    {:noreply, assign(socket, loading: false)}
  end

  # A pick cleared or edited while its lookup ran is gone; a late result
  # (or the exit from cancelling it) must not bring it back.
  def handle_async(:place_details, _result, %{assigns: %{selected: false}} = socket),
    do: {:noreply, assign(socket, loading: false)}

  def handle_async(
        :place_details,
        {:ok, {:ok, %{latitude: lat, longitude: lng, time_zone: time_zone} = details}},
        socket
      ) do
    notify_parent(socket, :selected, %{
      place_id: socket.assigns.selected_place_id,
      display_text: socket.assigns.selected_text,
      main_text: socket.assigns.selected_main_text,
      formatted_address: details[:formatted_address],
      types: details[:types] || [],
      latitude: lat,
      longitude: lng,
      time_zone: time_zone
    })

    {:noreply,
     assign(socket,
       loading: false,
       session_token: Ecto.UUID.generate()
     )}
  end

  def handle_async(:place_details, {:ok, {:error, reason}}, socket),
    do: {:noreply, lookup_failed(socket, Huddlz.Places.error_message(reason))}

  def handle_async(:place_details, {:ok, {:ok, _details}}, socket) do
    {:noreply,
     lookup_failed(
       socket,
       "That location did not include a time zone. Please choose another result."
     )}
  end

  def handle_async(:place_details, {:exit, _reason}, socket),
    do: {:noreply, lookup_failed(socket, nil)}

  # -- Private helpers --

  # A failed lookup leaves nothing selected: the picked text goes back into
  # the search box beside the error, so the picker never shows a place that
  # isn't applied.
  defp lookup_failed(socket, error) do
    if socket.assigns.notify_pending, do: notify_parent(socket, :cleared, nil)

    assign(socket,
      selected: false,
      search_text: socket.assigns.selected_text || "",
      selected_text: nil,
      selected_place_id: nil,
      selected_main_text: nil,
      error: error,
      loading: false
    )
  end

  defp try_select_highlighted(socket) do
    idx = socket.assigns.suggestion_index

    if idx >= 0 and socket.assigns.show_suggestions do
      suggestion = Enum.at(socket.assigns.suggestions, idx)

      select_suggestion(
        socket,
        suggestion.place_id,
        suggestion.display_text,
        suggestion.main_text
      )
    else
      socket
    end
  end

  defp reset_state(socket), do: socket |> cancel_async(:place_details) |> assign_blank()

  defp select_suggestion(socket, place_id, display_text, main_text) do
    socket =
      assign(socket,
        selected: true,
        selected_text: display_text,
        selected_place_id: place_id,
        selected_main_text: main_text,
        suggestions: [],
        show_suggestions: false,
        suggestion_index: -1,
        search_text: ""
      )

    session_token = socket.assigns.session_token
    if socket.assigns.notify_pending, do: notify_parent(socket, :pending, nil)

    socket
    |> assign(loading: true)
    |> start_async(:place_details, fn ->
      Huddlz.Places.place_details(place_id, session_token)
    end)
  end

  defp maybe_autocomplete(socket, text) when byte_size(text) < 2 do
    assign(socket,
      suggestions: [],
      show_suggestions: false,
      loading: false,
      error: nil
    )
  end

  defp maybe_autocomplete(socket, text) do
    session_token = socket.assigns.session_token
    opts = [types: socket.assigns.types, location_bias: socket.assigns.location_bias]

    socket
    |> assign(loading: true)
    |> start_async(:autocomplete, fn ->
      Huddlz.Places.autocomplete(text, session_token, opts)
    end)
  end

  defp notify_parent(%{assigns: %{notify_target: target}}, action, data)
       when not is_nil(target) do
    send_update(target, location_selection: {action, data})
  end

  defp notify_parent(socket, :selected, data) do
    send(self(), {:location_selected, socket.assigns.id, data})
  end

  defp notify_parent(socket, :cleared, _data) do
    send(self(), {:location_cleared, socket.assigns.id})
  end

  defp notify_parent(socket, :pending, _data) do
    send(self(), {:location_pending, socket.assigns.id})
  end
end
