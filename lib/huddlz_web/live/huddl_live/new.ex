defmodule HuddlzWeb.HuddlLive.New do
  @moduledoc """
  LiveView for creating a new huddl within a group.
  """
  use HuddlzWeb, :live_view

  import HuddlzWeb.Components.HuddlForm
  import HuddlzWeb.Components.UploadComponents
  import HuddlzWeb.HuddlLive.FormHelpers

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.Changes.CopyFromHuddl
  alias Huddlz.Communities.Huddl.CopyDefaults
  alias Huddlz.Communities.Huddl.CopySuggestion
  alias Huddlz.Storage.HuddlCoverImages
  alias HuddlzWeb.FormFocus
  alias HuddlzWeb.HuddlLive.CoverUpload
  alias HuddlzWeb.Layouts

  on_mount {HuddlzWeb.LiveUserAuth, :live_user_required}
  on_mount {HuddlzWeb.LiveUserAuth, :app}
  on_mount {HuddlzWeb.LiveUserAuth, :confirmed_user_required}

  @impl true
  def mount(%{"group_slug" => group_slug}, _session, socket) do
    user = socket.assigns.current_user

    with {:ok, group} <- get_group_by_slug(group_slug, user),
         :ok <- authorize({Huddl, :create, %{group_id: group.id}}, user) do
      {:ok, init_create_form_socket(socket, group, user)}
    else
      {:error, :not_found} ->
        {:ok,
         handle_error(socket, :not_found,
           resource_name: "Group",
           fallback_path: ~p"/discover?#{[scope: "groups"]}"
         )}

      {:error, :not_authorized} ->
        {:ok, refuse_create(socket, group_slug)}
    end
  end

  defp refuse_create(socket, group_slug) do
    handle_error(socket, :not_authorized,
      message: "You don't have permission to create huddlz for this group",
      resource_path: ~p"/groups/#{group_slug}"
    )
  end

  defp init_create_form_socket(socket, group, user) do
    socket
    |> assign_create_form(group, user)
    |> assign(:selected_location, nil)
    |> CoverUpload.init()
    |> assign(:copy_source, nil)
    |> assign(:copy_settled?, false)
    |> assign(:copy_cover?, false)
    |> assign(:leaving?, false)
    |> maybe_allow_image_upload()
  end

  defp maybe_allow_image_upload(%{assigns: %{uploads: %{huddl_cover_image: _}}} = socket),
    do: socket

  defp maybe_allow_image_upload(socket) do
    CoverUpload.allow(socket, socket.assigns.group.id)
  end

  defp assign_create_form(socket, group, user) do
    socket
    |> assign(:page_title, "Schedule a huddl")
    |> assign(:group, group)
    |> assign(:form, to_form(create_form(group, user, "form")))
    |> assign(:show_virtual_link, false)
    |> assign(:show_physical_location, true)
  end

  defp create_form(group, user, id) do
    tomorrow = Date.utc_today() |> Date.add(1)
    default_time = ~T[14:00:00]

    AshPhoenix.Form.for_create(Huddl, :create,
      domain: Huddlz.Communities,
      actor: user,
      id: id,
      params: %{
        "group_id" => group.id,
        "date" => Date.to_iso8601(tomorrow),
        "start_time" => Time.to_iso8601(default_time) |> String.slice(0..4),
        "duration_minutes" => "60"
      }
    )
  end

  # `?copy=<huddl id>` fills the form from another huddl of this group. Nothing
  # is saved until the organizer submits; an id they can't copy from leaves
  # the form empty. Whether the form is a copy, and of what, is settled once,
  # as it opens: later patches (the location modal) drop the param but keep
  # the copy, and a form opened empty stays empty.
  @impl true
  def handle_params(params, _uri, %{assigns: %{copy_settled?: false}} = socket) do
    socket = assign(socket, :copy_settled?, true)

    with %{"copy" => id} when is_binary(id) <- params,
         {:ok, source} <-
           fetch_copy_source(id, socket.assigns.group, socket.assigns.current_user),
         {:ok, socket} <- open_copy(socket, source) do
      {:noreply, socket}
    else
      _no_copy -> {:noreply, refresh_location(socket, nil)}
    end
  end

  def handle_params(_params, _uri, socket), do: {:noreply, socket}

  # The same read the copy itself makes, so the form asks for nothing the
  # copy would not be given.
  defp fetch_copy_source(id, %{id: group_id}, user) do
    with {:ok, _uuid} <- Ecto.UUID.cast(id),
         {:ok, %Huddl{group_id: ^group_id} = source} <-
           Communities.get_copy_source(id,
             actor: user,
             load: [:current_image_url, :huddl_template]
           ) do
      {:ok, source}
    else
      _not_copyable -> :error
    end
  end

  # The form's own validation has the last word: a source it refuses is never
  # put on the socket, whatever the read above returned a moment earlier.
  defp open_copy(socket, source) do
    date = CopySuggestion.date(source)
    start_time = CopyDefaults.local_start_time(source)
    duration = CopyDefaults.duration_minutes(source)

    socket = refresh_location(socket, source.group_location_id)
    location = socket.assigns.selected_location

    params =
      source
      |> CopyDefaults.attributes()
      |> Map.new(fn {field, value} -> {Atom.to_string(field), to_string(value)} end)
      |> Map.merge(%{
        "copied_from_id" => source.id,
        "group_id" => source.group_id,
        "group_location_id" => location && location.id,
        "date" => Date.to_iso8601(date),
        "start_time" => Calendar.strftime(start_time, "%H:%M"),
        "duration_minutes" => to_string(duration)
      })

    # Validating right away shows a removed location's error as the form opens.
    form =
      socket.assigns.group
      |> create_form(socket.assigns.current_user, "form-#{source.id}")
      |> AshPhoenix.Form.validate(params)

    if copies?(form, source) do
      {:ok,
       socket
       |> assign(:copy_source, source)
       |> assign(:copy_cover?, not is_nil(source.current_image_url))
       |> assign(:form, to_form(form))
       |> update_event_type_visibility(params)}
    else
      :error
    end
  end

  # A form opened as a copy stays one only while its latest validation still
  # accepts the copy. `updated` is the page after a validation; it is kept
  # unless the copy was refused. Once the huddl is gone or the organizer can
  # no longer copy it, the page leaves for the group's ordinary new huddl
  # form instead: a page of its own with an empty form, which never held the
  # copy. Nothing is emptied in place, where a change or a save already on
  # its way from the browser could fill the form back in.
  defp settle_copy(%{assigns: %{copy_source: nil}}, updated), do: updated

  defp settle_copy(%{assigns: %{copy_source: source}} = socket, updated) do
    if copies?(updated.assigns.form.source, source) do
      updated
    else
      socket
      |> assign(:leaving?, true)
      |> put_flash(:error, "That huddl can no longer be copied.")
      |> push_navigate(to: ~p"/groups/#{socket.assigns.group.slug}/huddlz/new", replace: true)
    end
  end

  # After a reconnect the browser puts back what a form held, but only into
  # a form with the same id, and it keeps a field it finds again under the
  # same id. A copy's form and fields are named for the huddl it copies, so
  # its details are never put back into a form that does not hold that copy.
  defp form_id(nil), do: "huddl-form"
  defp form_id(%Huddl{id: id}), do: "huddl-form-#{id}"

  # The same line held on the server, whatever a browser sends: each form
  # says which copy it is, and what it held is taken back only by the form
  # holding that copy.
  defp copy_token(nil), do: ""
  defp copy_token(%Huddl{id: id}), do: id

  defp refresh_location(socket, id) do
    %{group: group, current_user: actor} = socket.assigns
    locations = load_group_locations(group.id, actor)

    assign(socket,
      group_locations: locations,
      selected_location: Enum.find(locations, &(&1.id == id))
    )
  end

  defp choose_location(socket, id) do
    socket = refresh_location(socket, id)

    case socket.assigns.selected_location do
      nil -> clear_saved_location(socket)
      location -> apply_saved_location_to_form(socket, location)
    end
  end

  defp recover_location(socket, id) when is_binary(id), do: refresh_location(socket, id)
  defp recover_location(socket, _missing), do: socket

  defp refresh_selected_location(%{assigns: %{selected_location: %{id: id}}} = socket),
    do: refresh_location(socket, id)

  defp refresh_selected_location(socket), do: socket

  defp copies?(%AshPhoenix.Form{source: changeset}, %Huddl{id: id}),
    do: CopyFromHuddl.source_id(changeset) == id

  @impl true
  def handle_async(:prepare_cover, result, socket) do
    {:noreply, CoverUpload.finish(socket, result)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      unread_notification_count={@unread_notification_count}
      sidebar_owned_groups={@sidebar_owned_groups}
      active_group_slug={@group.slug}
      active_organize_section={:huddlz}
    >
      <div class="page-head">
        <div>
          <h1>Schedule a huddl</h1>
          <p>
            Creating a huddl for <strong>{@group.name}</strong>. Save privately while you prepare,
            or publish when it is ready for members.
          </p>
        </div>
      </div>

      <.copy_notice :if={@copy_source} source={@copy_source} />

      <.form
        for={@form}
        id={form_id(@copy_source)}
        phx-change="validate"
        phx-submit="save"
        phx-auto-recover="recover"
      >
        <input type="hidden" name="copy" value={copy_token(@copy_source)} />
        <input
          type="hidden"
          name="cover_choice"
          value={cover_choice(@uploads.huddl_cover_image.entries, @pending_image_id, @copy_cover?)}
        />
        <input type="hidden" name="location" value={@selected_location && @selected_location.id} />

        <.cover_image_panel
          id="huddl-cover-upload"
          upload={@uploads.huddl_cover_image}
          image_url={cover_url(assigns)}
          caption={cover_caption(assigns)}
          processing?={@upload_processing}
          image_error={@image_error}
          optional
        >
          <:actions>
            <.cover_slot_button phx-click="cancel_pending_image">Remove</.cover_slot_button>
          </:actions>
        </.cover_image_panel>

        <.basics_panel form={@form} />

        <.format_panel form={@form} />

        <.when_panel
          form={@form}
          duration_prompt="Select duration…"
          selected_location={@selected_location}
          date_help={suggested_date_help(@copy_source, @form)}
        >
          <:recurring_controls>
            <div class="form-row">
              <.toggle field={@form[:is_recurring]} label="Recurring huddl" />
              <p class="form-help">{recurring_help(@copy_source)}</p>
            </div>

            <%= if Phoenix.HTML.Form.normalize_value("checkbox", @form[:is_recurring].value) do %>
              <div class="form-row form-row-inline">
                <div class="form-col-md">
                  <.select
                    field={@form[:frequency]}
                    label="Frequency"
                    options={[
                      {"Weekly", "weekly"},
                      {"Every two weeks", "every_two_weeks"},
                      {"Monthly", "monthly"}
                    ]}
                  />
                </div>
                <div class="form-col-md">
                  <.input
                    field={@form[:repeat_until]}
                    type="date"
                    label="Repeat until"
                  />
                </div>
              </div>
            <% end %>
          </:recurring_controls>
        </.when_panel>

        <.where_panel
          form={@form}
          show_physical_location={@show_physical_location}
          show_virtual_link={@show_virtual_link}
          group_locations={@group_locations}
          selected_location={@selected_location}
          new_location_path={new_location_path(assigns)}
        />

        <.capacity_panel form={@form} is_public={@group.is_public} />

        <div class="form-foot is-flush huddl-create-actions">
          <.button
            id="publish-huddl"
            variant={:primary}
            type="submit"
            name="intent"
            value="publish"
            phx-disable-with="Publishing…"
          >
            Schedule huddl
          </.button>
          <.button
            id="save-huddl-draft"
            variant={:secondary}
            type="submit"
            name="intent"
            value="draft"
            phx-disable-with="Saving…"
          >
            Save as draft
          </.button>
          <.button variant={:muted} navigate={~p"/groups/#{@group.slug}"}>Cancel</.button>
        </div>
      </.form>

      <.location_modal
        group={@group}
        actor={@current_user}
        live_action={@live_action}
        cancel_path={new_huddl_path(assigns)}
      />
    </Layouts.app>
    """
  end

  # From deciding to leave until it is gone, the page acts on nothing more: a
  # change or a save already on its way from the form it was showing is
  # dropped.
  @impl true
  def handle_event(_event, _params, %{assigns: %{leaving?: true}} = socket) do
    {:noreply, socket}
  end

  def handle_event("cancel_image_upload", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :huddl_cover_image, ref)}
  end

  # Remove drops an uploaded cover first, then a copied one.
  @impl true
  def handle_event("cancel_pending_image", _params, %{assigns: %{pending_image_id: nil}} = socket) do
    {:noreply, assign(socket, :copy_cover?, false)}
  end

  def handle_event("cancel_pending_image", _params, socket) do
    {:noreply, CoverUpload.discard(socket)}
  end

  @impl true
  def handle_event("recover", %{"copy" => copy, "form" => fields} = params, socket) do
    if copy == copy_token(socket.assigns.copy_source) do
      socket =
        socket
        |> recover_location(params["location"])
        |> recover_cover(params["cover_choice"])

      {:noreply, validate_form(socket, fields)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("recover", _params, socket), do: {:noreply, socket}

  @impl true
  def handle_event("validate", %{"form" => params}, socket) do
    {:noreply, socket |> refresh_selected_location() |> validate_form(params)}
  end

  @impl true
  def handle_event("save", %{"form" => params} = event_params, socket) do
    socket = refresh_selected_location(socket)
    draft? = event_params["intent"] == "draft"

    params =
      params
      |> Map.put("group_id", socket.assigns.group.id)
      |> Map.put("draft", draft?)
      |> put_copy_source(socket.assigns)
      |> put_copy_params(socket.assigns)
      |> inject_saved_location_params(
        socket.assigns[:selected_location],
        socket.assigns.form,
        :save
      )

    case AshPhoenix.Form.submit(socket.assigns.form,
           params: params,
           actor: socket.assigns.current_user,
           before_submit: &maybe_set_pending_image(&1, socket.assigns[:pending_image_id])
         ) do
      {:ok, huddl} ->
        {message, path} =
          if Huddl.draft?(huddl) do
            {"Draft saved. Publish it when you are ready.",
             ~p"/groups/#{socket.assigns.group.slug}/huddlz/#{huddl.id}"}
          else
            {"Huddl created successfully!", ~p"/groups/#{socket.assigns.group.slug}"}
          end

        {:noreply,
         socket
         |> put_flash(:info, message)
         |> redirect(to: path)}

      {:error, form} ->
        {:noreply, save_failed(socket, form)}
    end
  end

  defp validate_form(socket, params) do
    params =
      params
      |> Map.put("group_id", socket.assigns.group.id)
      |> put_copy_source(socket.assigns)
      |> inject_saved_location_params(socket.assigns.selected_location, socket.assigns.form)

    form = AshPhoenix.Form.validate(socket.assigns.form, params)

    updated =
      socket
      |> update_event_type_visibility(params)
      |> assign(:form, to_form(form))

    socket |> settle_copy(updated) |> CoverUpload.drop_invalid_entries()
  end

  # Someone who stopped organizing the group while the form was open leaves
  # it the way they would have been kept out of it.
  defp save_failed(socket, form) do
    if Enum.any?(AshPhoenix.Form.raw_errors(form), &match?(%{class: :forbidden}, &1)) do
      socket
      |> assign(:leaving?, true)
      |> refuse_create(socket.assigns.group.slug)
    else
      updated =
        case AshPhoenix.Form.errors(form, format: :simple)[:pending_image_id] do
          nil -> socket
          message -> put_flash(socket, :error, message)
        end
        |> assign(:form, to_form(form))

      case settle_copy(socket, updated) do
        %{assigns: %{leaving?: true}} = leaving -> leaving
        kept -> FormFocus.first_error(kept, form_id(kept.assigns.copy_source))
      end
    end
  end

  @impl true
  def handle_info(_message, %{assigns: %{leaving?: true}} = socket), do: {:noreply, socket}

  def handle_info({:address_book_location_created, location}, socket) do
    case settle_copy(socket, choose_location(socket, location.id)) do
      %{assigns: %{leaving?: true}} = leaving -> {:noreply, leaving}
      kept -> {:noreply, push_patch(kept, to: new_huddl_path(kept.assigns))}
    end
  end

  def handle_info(:address_book_location_failed, socket) do
    {:noreply, put_flash(socket, :error, "Failed to save location")}
  end

  @impl true
  def handle_info({:saved_location_selected, "saved-location-picker", location}, socket) do
    {:noreply, settle_copy(socket, choose_location(socket, location.id))}
  end

  @impl true
  def handle_info({:saved_location_cleared, "saved-location-picker"}, socket) do
    {:noreply, settle_copy(socket, clear_saved_location(socket))}
  end

  # Which huddl is being copied was settled when the form opened. The browser
  # has no say in it, so whatever it sends for the copy is dropped.
  @copy_inputs ~w(copied_from_id copy_cover)

  defp put_copy_source(params, %{copy_source: nil}), do: Map.drop(params, @copy_inputs)

  defp put_copy_source(params, %{copy_source: source}) do
    params
    |> Map.drop(@copy_inputs)
    |> Map.put("copied_from_id", source.id)
  end

  # The form is the whole copy: a field the organizer cleared or hid stays
  # empty instead of falling back to the source's value.
  @copied_fields ~w(description virtual_link max_attendees)

  defp put_copy_params(params, %{copy_source: nil}), do: params

  defp put_copy_params(params, %{copy_cover?: copy_cover?}) do
    @copied_fields
    |> Enum.reduce(params, &Map.put_new(&2, &1, nil))
    |> Map.put("copy_cover", to_string(copy_cover?))
  end

  defp cover_choice([_entry | _], _pending, _copy?), do: "upload"
  defp cover_choice([], pending, _copy?) when not is_nil(pending), do: "upload"
  defp cover_choice([], nil, true), do: "keep"
  defp cover_choice([], nil, false), do: "none"

  # The new LiveView owns no upload from the previous connection. Recover the
  # choice without accepting a file identifier or substituting the source cover.
  defp recover_cover(socket, "upload") do
    socket
    |> assign(:copy_cover?, false)
    |> put_flash(:info, "Choose your cover file again to include it in this huddl.")
  end

  defp recover_cover(socket, "none"), do: assign(socket, :copy_cover?, false)
  defp recover_cover(socket, _keep), do: socket

  defp cover_url(%{pending_preview_url: url}) when is_binary(url), do: url

  defp cover_url(%{copy_cover?: true, copy_source: source}),
    do: HuddlCoverImages.url(source.current_image_url)

  defp cover_url(_assigns), do: nil

  defp cover_caption(%{pending_preview_url: url}) when is_binary(url),
    do: "Image uploaded · ready to publish."

  defp cover_caption(%{copy_cover?: true, copy_source: source}),
    do: "A copy of the #{short_date(source)} cover. Changing it here leaves the original alone."

  defp cover_caption(_assigns), do: nil

  attr :source, Huddl, required: true

  defp copy_notice(assigns) do
    ~H"""
    <div id="copy-notice" class="copy-notice" role="status">
      <span class="copy-notice-icon" aria-hidden="true">
        <.icon name="hero-document-duplicate" class="size-5" />
      </span>
      <div>
        <h2>Copied from “{@source.title}”</h2>
        <p>
          Everything from the {Calendar.strftime(local_date(@source), "%a, %b %-d")} huddl is filled in. Pick a date and check the details.
        </p>
        <p class="copy-notice-aside">RSVPs, photos and turnout stay with the original.</p>
      </div>
    </div>
    """
  end

  defp suggested_date_help(nil, _form), do: nil

  defp suggested_date_help(source, form) do
    suggested = CopySuggestion.date(source)

    if Phoenix.HTML.Form.input_value(form, :date) in [suggested, Date.to_iso8601(suggested)] do
      "Suggested: the next #{Calendar.strftime(suggested, "%A")}."
    end
  end

  defp recurring_help(%Huddl{huddl_template: %{} = template} = source) do
    "Copied as a one-off. The #{short_date(source)} huddl was part of #{series_phrase(template)}."
  end

  defp recurring_help(_source), do: "Repeats on a schedule until you stop it."

  defp series_phrase(%{interval: 1, unit: :week}), do: "a weekly series"
  defp series_phrase(%{interval: 1, unit: :month}), do: "a monthly series"
  defp series_phrase(%{interval: n, unit: unit}), do: "a series every #{n} #{unit}s"

  defp short_date(source), do: Calendar.strftime(local_date(source), "%b %-d")

  defp local_date(huddl),
    do: huddl.starts_at |> DateTime.shift_zone!(huddl.time_zone) |> DateTime.to_date()

  defp maybe_set_pending_image(changeset, nil), do: changeset

  defp maybe_set_pending_image(changeset, pending_image_id),
    do: Ash.Changeset.set_argument(changeset, :pending_image_id, pending_image_id)

  defp get_group_by_slug(slug, actor) do
    case Huddlz.Communities.get_by_slug(slug, actor: actor, load: [:owner]) do
      {:ok, nil} -> {:error, :not_found}
      {:ok, group} -> {:ok, group}
      {:error, _} -> {:error, :not_found}
    end
  end

  # The form's address and the address sheet's. An open copy keeps naming its
  # huddl in both, so a page mounted again from either, as after a reconnect,
  # asks for the same copy again and gets it only if it is still allowed.
  # Only the huddl this page already copies is ever written here; what an
  # address names once the form is open is ignored.
  defp new_huddl_path(%{group: group, copy_source: source}),
    do: ~p"/groups/#{group.slug}/huddlz/new?#{copy_query(source)}"

  defp new_location_path(%{group: group, copy_source: source}),
    do: ~p"/groups/#{group.slug}/huddlz/new/locations/new?#{copy_query(source)}"

  defp copy_query(nil), do: []
  defp copy_query(%Huddl{id: id}), do: [copy: id]
end
