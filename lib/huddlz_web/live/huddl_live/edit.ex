defmodule HuddlzWeb.HuddlLive.Edit do
  @moduledoc """
  LiveView for editing an existing huddl's details.
  """
  use HuddlzWeb, :live_view

  import HuddlzWeb.Components.HuddlForm
  import HuddlzWeb.Components.UploadComponents
  import HuddlzWeb.GroupUpdates, only: [follow: 2, skip_waiting_huddl_changes: 0]
  import HuddlzWeb.HuddlLive.FormHelpers

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.HuddlTemplate
  alias Huddlz.Storage.GroupImages
  alias Huddlz.Storage.HuddlCoverImages
  alias HuddlzWeb.Layouts
  alias HuddlzWeb.Live.Helpers.ImageUploadPipeline

  on_mount {HuddlzWeb.LiveUserAuth, :live_user_required}
  on_mount {HuddlzWeb.LiveUserAuth, :app}
  on_mount {HuddlzWeb.LiveUserAuth, :confirmed_user_required}

  @impl true
  def mount(_params, _session, socket) do
    {:ok, socket}
  end

  @impl true
  def handle_params(%{"group_slug" => group_slug, "id" => id} = params, _, socket) do
    if socket.assigns[:huddl] && socket.assigns.huddl.id == id do
      {:noreply, socket}
    else
      {:noreply, socket} = load_huddl(socket, group_slug, id)
      {:noreply, preset_edit_type(socket, params["edit_type"])}
    end
  end

  # `?edit_type=all` opens a recurring huddl on "Whole series", the way the
  # organizer's series entry links here.
  defp preset_edit_type(
         %{assigns: %{huddl: %{huddl_template: %HuddlTemplate{}}}} = socket,
         "all"
       ),
       do: apply_edit_type(socket, "all")

  defp preset_edit_type(socket, _edit_type), do: socket

  defp apply_edit_type(socket, type) do
    current_params = socket.assigns.form.source.params || %{}
    updated_params = Map.put(current_params, "edit_type", type)

    socket = update_event_type_visibility(socket, updated_params)

    form = AshPhoenix.Form.validate(socket.assigns.form, updated_params)
    assign(socket, :form, to_form(form))
  end

  defp load_huddl(socket, group_slug, id) do
    user = socket.assigns.current_user

    with {:ok, huddl} <- get_huddl(id, group_slug, user),
         true <- Huddl.editable_by?(huddl, user) do
      group_locations = load_group_locations(huddl.group.id, user)

      socket =
        socket
        |> follow(huddlz: huddl.group_id, locations: huddl.group_id)
        |> assign(:changed?, false)
        |> assign_edit_form(huddl, group_slug, user)
        |> assign(:group_locations, group_locations)
        |> assign(
          :selected_location,
          Enum.find(group_locations, &(&1.id == huddl.group_location_id))
        )
        |> ImageUploadPipeline.allow_cover(:huddl_cover_image, huddl.group.id)

      {:noreply, socket}
    else
      {:error, :not_found} ->
        {:noreply,
         socket
         |> put_flash(:error, "This huddl is no longer available.")
         |> redirect(to: ~p"/agenda")}

      false ->
        {:noreply,
         not_authorized(socket, "edit this huddl", ~p"/groups/#{group_slug}/huddlz/#{id}")}
    end
  end

  defp assign_edit_form(socket, huddl, group_slug, user) do
    # Extract date/time/duration from existing starts_at/ends_at
    local_starts_at = DateTime.shift_zone!(huddl.starts_at, huddl.time_zone)
    date = DateTime.to_date(local_starts_at)
    start_time = DateTime.to_time(local_starts_at)
    duration_minutes = DateTime.diff(huddl.ends_at, huddl.starts_at, :minute)

    form =
      AshPhoenix.Form.for_update(huddl, :update,
        domain: Huddlz.Communities,
        actor: user,
        forms: [auto?: true]
      )

    # Pre-populate virtual args from existing data
    # All params must be set in a single validate call since validate replaces params
    initial_params = %{
      "date" => Date.to_iso8601(date),
      "start_time" => Calendar.strftime(start_time, "%H:%M"),
      "duration_minutes" => to_string(duration_minutes),
      "max_attendees" => if(huddl.max_attendees, do: to_string(huddl.max_attendees), else: ""),
      "event_type" => to_string(huddl.event_type),
      "physical_location" => huddl.physical_location || "",
      "virtual_link" => huddl.virtual_link || ""
    }

    initial_params = maybe_add_recurring_params(initial_params, huddl)

    form = AshPhoenix.Form.validate(form, initial_params)

    socket
    |> assign(:page_title, huddl.title)
    |> assign(:group_slug, group_slug)
    |> assign(:huddl, huddl)
    |> assign(:show_physical_location, huddl.event_type in [:in_person, :hybrid])
    |> assign(:show_virtual_link, huddl.event_type in [:virtual, :hybrid])
    |> assign(:form, to_form(form))
  end

  defp maybe_add_recurring_params(params, %{huddl_template: %HuddlTemplate{} = series}) do
    Map.merge(params, %{
      "repeat_until" => series.repeat_until,
      "frequency" => series |> HuddlTemplate.cadence() |> to_string()
    })
  end

  defp maybe_add_recurring_params(params, _one_off), do: params

  @impl true
  def handle_async(:prepare_cover, result, socket) do
    {:noreply, ImageUploadPipeline.finish(socket, result)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      unread_notification_count={@unread_notification_count}
      sidebar_owned_groups={@sidebar_owned_groups}
      active_group_slug={@group_slug}
      active_organize_section={:huddlz}
    >
      <div class="page-head">
        <div>
          <h1>Editing {@huddl.title}</h1>
          <p id="attendee-notification-explanation">
            {if @huddl.status == :draft and not @changed?,
              do: "This is a draft, so only organizers can see it."} Updates to the title, time, location, or privacy will notify affected people who RSVPd or are on the waitlist.
          </p>
        </div>
      </div>

      <.form for={@form} id="huddl-form" phx-change="validate" phx-submit="save">
        <%= if @huddl.huddl_template do %>
          <div class="panel">
            <div class="edit-scope-row">
              <%= case edit_type_value(@form) do %>
                <% "all" -> %>
                  <span class="eyebrow eyebrow-warn">Editing every upcoming date</span>
                  <p>
                    What you change here applies to this date and every later one. Anything you leave alone stays as it is on each date, and cancelled dates stay cancelled. Dates you moved to another day only move again if you change the day or how often it repeats.
                  </p>
                <% _ -> %>
                  <span class="eyebrow">Editing one date</span>
                  <p>
                    This is a recurring huddl. Changes apply only to <strong>{format_huddl_date(@huddl)}</strong>.
                  </p>
              <% end %>
              <input
                type="hidden"
                id={@form[:edit_type].id}
                name={@form[:edit_type].name}
                value={edit_type_value(@form)}
              />
              <div class="chip-group">
                <button
                  type="button"
                  class={["chip", edit_type_value(@form) == "instance" && "is-active"]}
                  phx-click="set_edit_type"
                  phx-value-type="instance"
                >
                  Just this huddl
                </button>
                <button
                  type="button"
                  class={["chip", edit_type_value(@form) == "all" && "is-active"]}
                  phx-click="set_edit_type"
                  phx-value-type="all"
                >
                  Whole series
                </button>
              </div>
              <%!-- The form forgets what isn't on the page, and the schedule only shows for
              the whole series. Above the buttons, these would take the focus off the one
              that was pressed. --%>
              <input
                :for={field <- [@form[:frequency], @form[:repeat_until]]}
                :if={edit_type_value(@form) != "all"}
                type="hidden"
                name={field.name}
                value={field.value}
              />
            </div>
          </div>
        <% end %>

        <.basics_panel form={@form} />

        <.format_panel form={@form} />

        <.when_panel
          form={@form}
          selected_location={@selected_location}
        >
          <:recurring_controls>
            <.repeat_fields
              :if={@huddl.huddl_template && edit_type_value(@form) == "all"}
              form={@form}
            />
          </:recurring_controls>
        </.when_panel>

        <.where_panel
          form={@form}
          show_physical_location={@show_physical_location}
          show_virtual_link={@show_virtual_link}
          group_locations={@group_locations}
          selected_location={@selected_location}
          new_location_path={~p"/groups/#{@group_slug}/huddlz/#{@huddl.id}/edit/locations/new"}
        />

        <.cover_image_panel
          id="huddl-cover-upload"
          upload={@uploads.huddl_cover_image}
          image_url={cover_url(@pending_preview_url, @huddl)}
          caption={cover_caption(@pending_preview_url, @huddl)}
          processing?={@upload_processing}
          image_error={ImageUploadPipeline.edit_cover_error(@image_error, @form, @pending_image_id)}
          saved_image_url={cover_url(nil, @huddl)}
        >
          <:actions>
            <.cover_slot_button :if={@pending_preview_url} phx-click="cancel_pending_image">
              Discard
            </.cover_slot_button>
            <.cover_slot_button
              :if={!@pending_preview_url && @huddl.current_image_url}
              phx-click="remove_current_image"
            >
              Remove
            </.cover_slot_button>
          </:actions>
        </.cover_image_panel>
        <.button :if={@image_error} variant={:muted} type="button" phx-click="cancel_pending_image">
          Discard replacement
        </.button>
        <div role="status">
          <.series_cover_notice :if={@pending_preview_url && edit_type_value(@form) == "all"} />
        </div>

        <.capacity_panel form={@form} is_public={@huddl.group.is_public} />

        <div role="status">
          <.changed_notice
            :if={@changed?}
            path={
              ~p"/groups/#{@group_slug}/huddlz/#{@huddl.id}/edit?#{%{edit_type: edit_type_value(@form)}}"
            }
          />
        </div>

        <div class="form-foot is-flush">
          <.button variant={:primary} type="submit" phx-disable-with="Saving…">
            Save changes
          </.button>
          <.button variant={:secondary} navigate={~p"/groups/#{@group_slug}/huddlz/#{@huddl.id}"}>
            Cancel
          </.button>
        </div>
      </.form>

      <.location_modal
        group={@huddl.group}
        actor={@current_user}
        live_action={@live_action}
        cancel_path={~p"/groups/#{@group_slug}/huddlz/#{@huddl.id}/edit"}
      />
    </Layouts.app>
    """
  end

  attr :path, :string, required: true

  defp changed_notice(assigns) do
    ~H"""
    <div id="huddl-changed-notice" class="copy-notice">
      <span class="copy-notice-icon" aria-hidden="true">
        <.icon name="hero-arrow-path" class="size-5" />
      </span>
      <div>
        <h2>This huddl was changed while you had it open</h2>
        <p>If you save now, you may undo some of it.</p>
        <.link navigate={@path} class="btn-secondary mt-3">Show the latest and start over</.link>
      </div>
    </div>
    """
  end

  defp series_cover_notice(assigns) do
    ~H"""
    <div id="series-cover-notice" class="copy-notice">
      <span class="copy-notice-icon" aria-hidden="true">
        <.icon name="hero-exclamation-triangle" class="size-5" />
      </span>
      <div>
        <h2>This cover goes on every later date too</h2>
        <p>
          Saving puts it on this date and every later one, replacing any cover you chose for a single date. Cancelled dates keep theirs.
        </p>
      </div>
    </div>
    """
  end

  # What the slot shows: the new cover, else the huddl's own, else the
  # group's, which the huddl falls back to.
  defp cover_url(pending, _huddl) when is_binary(pending), do: pending

  defp cover_url(_pending, %{current_image_url: url}) when is_binary(url),
    do: HuddlCoverImages.url(url)

  defp cover_url(_pending, %{group: %{current_image_url: url}}) when is_binary(url),
    do: GroupImages.url(url)

  defp cover_url(_pending, _huddl), do: nil

  defp cover_caption(pending, _huddl) when is_binary(pending),
    do: "New image uploaded. Save to apply."

  defp cover_caption(_pending, %{current_image_url: url}) when is_binary(url),
    do: "Current image."

  defp cover_caption(_pending, %{group: %{current_image_url: url}}) when is_binary(url),
    do: "Using the group's image. Upload one specific to this huddl to replace it here."

  defp cover_caption(_pending, _huddl), do: nil

  defp edit_type_value(form) do
    case AshPhoenix.Form.value(form.source, :edit_type) do
      "all" -> "all"
      _ -> "instance"
    end
  end

  defp format_huddl_date(huddl) do
    huddl.starts_at
    |> DateTime.shift_zone!(huddl.time_zone)
    |> Calendar.strftime("%a, %b %-d")
  end

  @impl true
  def handle_event("set_edit_type", %{"type" => type}, socket) when type in ["instance", "all"] do
    {:noreply, apply_edit_type(socket, type)}
  end

  @impl true
  def handle_event("cancel_image_upload", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :huddl_cover_image, ref)}
  end

  @impl true
  def handle_event("cancel_pending_image", _params, socket) do
    {:noreply, socket |> ImageUploadPipeline.discard() |> assign(:image_error, nil)}
  end

  @impl true
  def handle_event("remove_current_image", _params, socket) do
    huddl = socket.assigns.huddl

    case Communities.get_current_huddl_cover_image(huddl.id) do
      {:ok, image} when not is_nil(image) ->
        Communities.soft_delete_huddl_cover_image(image, actor: socket.assigns.current_user)

        {:ok, updated_huddl} =
          get_huddl(huddl.id, socket.assigns.group_slug, socket.assigns.current_user)

        {:noreply, socket |> assign(:huddl, updated_huddl) |> put_flash(:info, "Image removed")}

      _ ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_event("validate", %{"form" => params}, socket) do
    params =
      inject_saved_location_params(
        params,
        socket.assigns[:selected_location],
        socket.assigns.form
      )

    socket = update_event_type_visibility(socket, params)

    form = AshPhoenix.Form.validate(socket.assigns.form, params)

    {:noreply,
     socket
     |> assign(:form, to_form(form))
     |> ImageUploadPipeline.drop_invalid_entries()}
  end

  @impl true
  def handle_event("save", %{"form" => params}, socket) do
    params =
      params
      |> inject_saved_location_params(
        socket.assigns[:selected_location],
        socket.assigns.form,
        :save
      )

    case ImageUploadPipeline.submit_edit(socket, params) do
      {:ok, _huddl} ->
        {:noreply,
         socket
         |> put_flash(:info, "Huddl updated.")
         |> redirect(
           to: ~p"/groups/#{socket.assigns.huddl.group.slug}/huddlz/#{socket.assigns.huddl.id}"
         )}

      refused ->
        {:noreply,
         socket
         |> ImageUploadPipeline.refresh_saved_cover(:huddl, [
           :current_image_url,
           group: :current_image_url
         ])
         |> ImageUploadPipeline.save_failed(refused, "huddl-form")}
    end
  end

  @impl true
  def handle_info({:address_book_location_created, location}, socket) do
    group_locations =
      load_group_locations(socket.assigns.huddl.group.id, socket.assigns.current_user)

    {:noreply,
     socket
     |> assign(:group_locations, group_locations)
     |> put_saved_location(location)
     |> push_patch(
       to: ~p"/groups/#{socket.assigns.group_slug}/huddlz/#{socket.assigns.huddl.id}/edit"
     )}
  end

  def handle_info({:locations_changed, group_id}, socket),
    do: {:noreply, refresh_group_locations(socket, group_id)}

  # What is typed here stays. Other dates of a series can change the series, and
  # an RSVP is news of the huddl too but changes nothing on this page.
  def handle_info({:huddl_changed, _id}, %{assigns: %{huddl: huddl}} = socket) do
    skip_waiting_huddl_changes()
    latest = get_huddl(huddl.id, socket.assigns.group_slug, socket.assigns.current_user)
    {:noreply, update(socket, :changed?, &(&1 or edited?(huddl, latest)))}
  end

  def handle_info(:address_book_location_failed, socket) do
    {:noreply, put_flash(socket, :error, "We couldn't save that location. Please try again.")}
  end

  @impl true
  def handle_info({:saved_location_selected, "saved-location-picker", location}, socket) do
    {:noreply, put_saved_location(socket, location)}
  end

  @edited [
    :title,
    :description,
    :starts_at,
    :ends_at,
    :event_type,
    :physical_location,
    :group_location_id,
    :virtual_link,
    :max_attendees,
    :is_private,
    :published_at,
    :cancelled_at
  ]

  defp edited?(huddl, {:ok, latest}), do: shown(huddl) != shown(latest)
  defp edited?(_huddl, {:error, :not_found}), do: true

  @schedule [:starts_at_local, :ends_at_local, :time_zone, :interval, :unit, :repeat_until]

  defp shown(%{huddl_template: series} = huddl),
    do: {Map.take(huddl, @edited), Map.take(series || %{}, @schedule)}

  defp get_huddl(id, group_slug, user) do
    case Communities.get_huddl(id,
           actor: user,
           load: [
             :creator,
             :huddl_template,
             :status,
             :visible_virtual_link,
             :current_image_url,
             group: [:current_image_url]
           ]
         ) do
      {:ok, %{group: %{slug: ^group_slug}} = huddl} ->
        {:ok, huddl}

      _ ->
        {:error, :not_found}
    end
  end
end
