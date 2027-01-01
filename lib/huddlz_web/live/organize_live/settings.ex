defmodule HuddlzWeb.OrganizeLive.Settings do
  @moduledoc """
  Everything about a group that is its owner's to change: its details, cover
  image and visibility, who owns it, and whether it is archived.
  """
  use HuddlzWeb, :live_view

  import HuddlzWeb.Components.UploadComponents
  import HuddlzWeb.OrganizeLive.Workspace, only: [member_name: 1]

  import HuddlzWeb.HuddlLive.FormHelpers,
    only: [
      group_error: 2,
      group_location_field: 1,
      inject_group_location_param: 2,
      put_group_location: 2,
      mark_untouched_group_location: 2
    ]

  alias Huddlz.Communities
  alias Huddlz.Storage.GroupImages
  alias HuddlzWeb.Layouts
  alias HuddlzWeb.Live.Helpers.ImageUploadPipeline
  alias HuddlzWeb.OrganizeLive.Workspace
  alias Phoenix.LiveView.JS

  on_mount {HuddlzWeb.LiveUserAuth, :live_user_required}
  on_mount {HuddlzWeb.LiveUserAuth, :app}
  on_mount {HuddlzWeb.LiveUserAuth, :confirmed_user_required}

  @impl true
  def mount(%{"group_slug" => slug}, _session, socket) do
    user_id = socket.assigns.current_user.id

    case Workspace.open(socket, slug) do
      {:ok, %{assigns: %{group: %{owner_id: ^user_id} = group}} = socket} ->
        {:ok, socket |> assign_edit_form(group) |> assign_ownership()}

      {:ok, socket} ->
        {:ok, not_authorized(socket, "change this group's settings", ~p"/organize/#{slug}")}

      {:error, socket} ->
        {:ok, socket}
    end
  end

  defp assign_edit_form(socket, group) do
    form =
      AshPhoenix.Form.for_update(group, :update_details,
        actor: socket.assigns.current_user,
        forms: [auto?: true],
        transform_errors: &group_error/2
      )
      |> to_form()

    socket
    |> assign(:form, form)
    |> assign(:original_slug, group.slug)
    |> assign(:slug_changed, false)
    |> assign(:archive_dialog_open, false)
    |> assign(:remove_image_dialog_open, false)
    |> assign(:selected_location_data, build_initial_location_data(group))
    |> ImageUploadPipeline.allow_cover(:group_image, group.id)
  end

  defp assign_ownership(socket) do
    socket
    |> assign_new_owners()
    |> assign(:new_owner_form, to_form(%{"member_id" => ""}, as: :new_owner))
    |> assign(:new_owner, nil)
    |> assign(:transfer_form, transfer_form())
  end

  defp assign_new_owners(%{assigns: %{group: group, current_user: user}} = socket) do
    members =
      Communities.get_by_group!(group.id,
        actor: user,
        load: [:user],
        query: [sort: [created_at: :asc]]
      )

    assign(socket, :new_owners, Enum.reject(members, &(&1.role == :owner)))
  end

  defp transfer_form(params \\ %{"confirmation" => ""}), do: to_form(params, as: :transfer)

  @impl true
  def handle_async(:prepare_cover, result, socket),
    do: {:noreply, ImageUploadPipeline.finish(socket, result)}

  @impl true
  def render(assigns) do
    selected_public? = public_group?(assigns.form)

    assigns =
      assigns
      |> assign(:selected_public?, selected_public?)
      |> assign(
        :visibility_changed?,
        visibility_changed?(assigns.group.is_public, selected_public?)
      )

    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      unread_notification_count={@unread_notification_count}
      sidebar_owned_groups={@sidebar_owned_groups}
      active_group_slug={@group.slug}
      active_organize_section={:settings}
    >
      <.page_head title="Group settings">
        What people see of {@group.name}, who can find it, and who owns it.
      </.page_head>

      <section :if={@group.archived_at} id="group-archived" class="panel" role="status">
        <.panel_head title="This group is archived" />
        <p class="muted">
          Members keep access to its history. New activity is closed until you restore it.
        </p>
        <.button
          id="restore-group"
          variant={:primary}
          class="mt-4"
          phx-click="restore_group"
          phx-disable-with="Restoring..."
        >
          Restore group
        </.button>
      </section>

      <.form
        :if={is_nil(@group.archived_at)}
        for={@form}
        id="edit-group-form"
        phx-change="validate"
        phx-submit="update_group"
      >
        <div class="panel">
          <.panel_head title="The basics" />
          <div class="form-grid">
            <.input
              field={@form[:name]}
              label="Group name"
              autocomplete="off"
            />

            <.input
              field={@form[:slug]}
              label="Web address"
              control_class="slug-control"
              help={
                !@slug_changed &&
                  "Your group is available at: #{url(~p"/groups/#{@form[:slug].value || "..."}")}"
              }
            >
              <:prefix>
                <span class="slug-prefix">huddlz.com/groups/</span>
              </:prefix>
              <:details :if={@slug_changed}>
                <div class="slug-warn">
                  <h3>Old links will stop working</h3>
                  <p>Anyone who saved the old address will need the new one.</p>
                  <p>Old: <span class="mono">{url(~p"/groups/#{@original_slug}")}</span></p>
                  <p>New: <span class="mono">{url(~p"/groups/#{@form[:slug].value}")}</span></p>
                </div>
              </:details>
            </.input>

            <.textarea
              field={@form[:description]}
              label="Description"
              rows="4"
            />

            <.group_location_field
              form={@form}
              selected={@selected_location_data}
              placeholder="Search for a city or region..."
            />
          </div>
        </div>

        <div class="panel">
          <.panel_head title="Cover image" />

          <.cover_upload
            id="group-cover-upload"
            upload={@uploads.group_image}
            image_url={@pending_preview_url || GroupImages.url(@group.current_image_url)}
            caption={
              if @pending_preview_url,
                do: "New image uploaded. Save to apply.",
                else: "Current image. Upload a new one to replace it."
            }
            processing?={@upload_processing}
            image_error={ImageUploadPipeline.edit_cover_error(@image_error, @form, @pending_image_id)}
            saved_image_url={GroupImages.url(@group.current_image_url)}
          >
            <:actions>
              <%= if @pending_preview_url do %>
                <.button
                  variant={:primary}
                  type="submit"
                  class="btn-sm"
                  phx-disable-with="Saving..."
                >
                  Save
                </.button>
                <.cover_slot_button phx-click="cancel_pending_image">Remove</.cover_slot_button>
              <% else %>
                <.cover_slot_button
                  id="open-remove-group-image-dialog"
                  phx-click={JS.push_focus() |> JS.push("open_remove_image_dialog")}
                >
                  Remove
                </.cover_slot_button>
              <% end %>
            </:actions>
          </.cover_upload>
          <.button :if={@image_error} variant={:muted} type="button" phx-click="cancel_pending_image">
            Discard replacement
          </.button>
        </div>

        <div class="panel">
          <.panel_head
            title="Visibility"
            sub="Choose who can find this group and its huddlz."
            class="visibility-panel-head"
          >
            <div
              id="group-visibility-current"
              class="visibility-current"
            >
              <span>Current visibility</span>
              <strong>{visibility_label(@group.is_public)}</strong>
            </div>
          </.panel_head>
          <div class="settings-list row-list pref-list">
            <div
              id="group-visibility-selection"
              class="row visibility-selection"
            >
              <div>
                <div id="group-visibility-label" class="row-title">
                  {visibility_label(@selected_public?)} group
                </div>
                <div id="group-visibility-description" class="row-desc">
                  {visibility_description(@selected_public?)}
                </div>
              </div>
              <label id="group-public-toggle-label" for="group-is-public" class="sr-only">
                Public group
              </label>
              <label class="toggle visibility-toggle">
                <input type="hidden" name={@form[:is_public].name} value="false" />
                <input
                  id="group-is-public"
                  type="checkbox"
                  name={@form[:is_public].name}
                  value="true"
                  checked={@selected_public?}
                  role="switch"
                  aria-checked={to_string(@selected_public?)}
                  aria-labelledby="group-public-toggle-label"
                  aria-describedby="group-visibility-description group-visibility-consequence"
                />
                <span class="track"></span>
              </label>
            </div>
          </div>
          <div
            id="group-visibility-consequence"
            class={@visibility_changed? && "visibility-consequence visibility-consequence-pending"}
            role="status"
            aria-live="polite"
          >
            <%= if @visibility_changed? do %>
              <.icon name="hero-arrow-right" class="visibility-consequence-icon size-4" />
              <span>{visibility_consequence(@group.is_public, @selected_public?)}</span>
            <% end %>
          </div>
        </div>

        <div class="form-foot">
          <.button variant={:primary} type="submit" phx-disable-with="Saving...">
            Save changes
          </.button>
          <.button variant={:secondary} navigate={~p"/groups/#{@original_slug}"}>
            Cancel
          </.button>
        </div>
      </.form>

      <section
        id="group-danger-zone"
        class="panel mt-6 border-error/40"
        aria-labelledby="group-danger-zone-title"
      >
        <.panel_head id="group-danger-zone-title" title="Danger zone" />

        <h3 class="font-bold">Transfer ownership</h3>
        <p class="muted">
          {if @new_owners == [],
            do: "Add a member before transferring ownership.",
            else: "Give someone final control of this group. You will remain an organizer."}
        </p>
        <.form
          :if={@new_owners != []}
          for={@new_owner_form}
          id="new-owner-form"
          phx-change="choose_new_owner"
          class="mt-4"
        >
          <.select
            field={@new_owner_form[:member_id]}
            label="New owner"
            prompt="Choose an existing member"
            options={Enum.map(@new_owners, &{member_name(&1), &1.id})}
          />
          <.button
            id="open-transfer-ownership"
            variant={:destructive}
            class="mt-4"
            phx-click={JS.push_focus() |> JS.push("open_transfer_dialog")}
          >
            Transfer group ownership
          </.button>
        </.form>

        <div :if={is_nil(@group.archived_at)} class="mt-6 border-t border-(--line) pt-6">
          <h3 class="font-bold">Archive this group</h3>
          <p class="muted">
            It leaves discovery and closes to new activity. Members keep their history and memberships. You can restore it later.
          </p>
          <.button
            id="archive-group"
            variant={:destructive}
            class="mt-4"
            phx-click={JS.push_focus() |> JS.push("open_archive_dialog")}
          >
            Archive group
          </.button>
        </div>
      </section>

      <.confirm_dialog
        :if={@new_owner}
        id="transfer-ownership-dialog"
        title={"Transfer ownership to #{member_name(@new_owner)}?"}
        on_cancel="close_transfer_dialog"
        cancel_id="cancel-transfer-ownership"
        cancel_label="Keep ownership"
        confirm_id="confirm-transfer-ownership"
        confirm_label="Transfer ownership"
        phx-click="transfer_ownership"
        phx-disable-with="Transferring..."
        disabled={@transfer_form[:confirmation].value != to_string(@group.name)}
      >
        <p>
          The selected member becomes the owner of {@group.name}. You will become an organizer. You cannot reverse this transfer without the new owner’s cooperation.
        </p>
        <:details>
          <.form
            for={@transfer_form}
            id="transfer-ownership-form"
            class="mt-4"
            phx-change="confirm_transfer"
            phx-submit="transfer_ownership"
          >
            <.input
              field={@transfer_form[:confirmation]}
              label={"Type #{@group.name} to confirm"}
              autocomplete="off"
              help="Ownership transfer changes who controls the group immediately."
            />
          </.form>
        </:details>
      </.confirm_dialog>

      <.confirm_dialog
        :if={@archive_dialog_open}
        id="archive-group-dialog"
        icon="hero-archive-box"
        title={"Archive #{@group.name}?"}
        on_cancel="close_archive_dialog"
        cancel_label="Keep group open"
        confirm_label="Yes, archive group"
        phx-click="archive_group"
        phx-disable-with="Archiving..."
      >
        <p>
          Members keep access to the group's history and will be notified that it is archived. New activity is closed until you restore it.
        </p>
      </.confirm_dialog>

      <.confirm_dialog
        :if={@remove_image_dialog_open}
        id="remove-group-image-dialog"
        icon="hero-photo"
        eyebrow="Group cover"
        title="Remove this group cover image?"
        on_cancel="cancel_remove_image"
        cancel_id="cancel-remove-group-image"
        cancel_label="Keep image"
        confirm_id="confirm-remove-group-image"
        confirm_label="Remove image"
        phx-click="remove_image"
        phx-disable-with="Removing…"
      >
        <p>
          The current cover for <strong>{@group.name}</strong> will be removed. Group and
          huddl cards will use the <strong>branded group fallback</strong> until a new cover
          is uploaded.
        </p>
      </.confirm_dialog>
    </Layouts.app>
    """
  end

  @impl true
  def handle_event("choose_new_owner", %{"new_owner" => params}, socket),
    do: {:noreply, assign(socket, :new_owner_form, to_form(params, as: :new_owner))}

  def handle_event("open_transfer_dialog", _params, socket) do
    case new_owner(socket, socket.assigns.new_owner_form[:member_id].value) do
      nil ->
        {:noreply, put_flash(socket, :error, "Choose who to hand the group to first.")}

      member ->
        {:noreply, assign(socket, new_owner: member, transfer_form: transfer_form())}
    end
  end

  def handle_event("close_transfer_dialog", _params, socket),
    do: {:noreply, assign(socket, :new_owner, nil)}

  def handle_event("confirm_transfer", %{"transfer" => params}, socket),
    do: {:noreply, assign(socket, :transfer_form, transfer_form(params))}

  def handle_event("transfer_ownership", _params, %{assigns: %{new_owner: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("transfer_ownership", _params, socket) do
    %{group: group, new_owner: new_owner, transfer_form: form} = socket.assigns

    if form[:confirmation].value == to_string(group.name),
      do: transfer(socket, group, new_owner),
      else:
        {:noreply,
         put_flash(socket, :error, "Type the group name exactly to transfer ownership.")}
  end

  def handle_event("open_archive_dialog", _, socket),
    do: {:noreply, assign(socket, :archive_dialog_open, true)}

  def handle_event("close_archive_dialog", _, socket),
    do: {:noreply, assign(socket, :archive_dialog_open, false)}

  def handle_event("archive_group", _, socket) do
    case Communities.archive_group(socket.assigns.group, actor: socket.assigns.current_user) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(:info, "Group archived")
         |> push_navigate(to: ~p"/groups/#{socket.assigns.group.slug}")}

      {:error, %{errors: [%{message: message} | _]}} ->
        {:noreply, socket |> assign(:archive_dialog_open, false) |> put_flash(:error, message)}

      {:error, _error} ->
        {:noreply,
         socket
         |> assign(:archive_dialog_open, false)
         |> put_flash(:error, "Unable to archive this group.")}
    end
  end

  def handle_event("restore_group", _, socket) do
    case Communities.restore_group(socket.assigns.group, actor: socket.assigns.current_user) do
      {:ok, group} ->
        {:noreply,
         socket
         |> put_flash(:info, "Group restored")
         |> push_navigate(to: ~p"/groups/#{group.slug}")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Unable to restore this group.")}
    end
  end

  def handle_event("validate", %{"form" => params}, socket) do
    params = mark_untouched_group_location(params, socket.assigns)

    form =
      socket.assigns.form.source
      |> AshPhoenix.Form.validate(params)
      |> to_form()

    slug_changed = params["slug"] != socket.assigns.original_slug

    {:noreply,
     socket
     |> assign(:form, form)
     |> assign(:slug_changed, slug_changed)
     |> ImageUploadPipeline.drop_invalid_entries()}
  end

  @impl true
  def handle_event("cancel_image_upload", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :group_image, ref)}
  end

  @impl true
  def handle_event("cancel_pending_image", _params, socket) do
    {:noreply, socket |> ImageUploadPipeline.discard() |> assign(:image_error, nil)}
  end

  @impl true
  def handle_event("open_remove_image_dialog", _params, socket) do
    {:noreply,
     assign(
       socket,
       :remove_image_dialog_open,
       !is_nil(socket.assigns.group.current_image_url)
     )}
  end

  @impl true
  def handle_event("cancel_remove_image", _params, socket) do
    {:noreply, assign(socket, :remove_image_dialog_open, false)}
  end

  @impl true
  def handle_event(
        "remove_image",
        _params,
        %{assigns: %{remove_image_dialog_open: true}} = socket
      ) do
    group = socket.assigns.group
    user = socket.assigns.current_user

    case soft_delete_all_group_images(group, user) do
      :ok ->
        {:ok, updated_group} = Ash.load(group, [:current_image_url], actor: user)

        {:noreply,
         socket
         |> put_flash(:info, "Image removed")
         |> assign(:remove_image_dialog_open, false)
         |> assign(:group, updated_group)}

      {:error, _} ->
        {:noreply,
         socket
         |> assign(:remove_image_dialog_open, false)
         |> put_flash(:error, "We couldn't remove that picture. Please try again.")}
    end
  end

  def handle_event("remove_image", _params, socket), do: {:noreply, socket}

  @impl true
  def handle_event("update_group", %{"form" => params}, socket) do
    params = inject_group_location_param(params, socket.assigns.selected_location_data)

    case ImageUploadPipeline.submit_edit(socket, params) do
      {:ok, updated_group} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           "Group updated. Visibility is now #{visibility_value(updated_group.is_public)}."
         )
         |> redirect(to: ~p"/groups/#{updated_group.slug}")}

      refused ->
        {:noreply,
         socket
         |> ImageUploadPipeline.refresh_saved_cover(:group, :current_image_url)
         |> ImageUploadPipeline.save_failed(refused, "edit-group-form")}
    end
  end

  @impl true
  def handle_info({:location_selected, "group-location", place}, socket),
    do: {:noreply, put_group_location(socket, place)}

  def handle_info({:location_cleared, "group-location"}, socket),
    do: {:noreply, put_group_location(socket, nil)}

  def handle_info({change, _group_id}, %{assigns: %{group: %{slug: slug}}} = socket)
      when change in [:group_changed, :group_membership_changed] do
    case Workspace.refresh(socket) do
      {:ok, %{assigns: %{group: %{slug: ^slug}}} = socket} ->
        socket = assign_new_owners(socket)
        # Whoever is about to become the owner may have left.
        {:noreply, update(socket, :new_owner, &(&1 && new_owner(socket, &1.id)))}

      # The form still has the old address, so it starts over at the new one.
      {:ok, %{assigns: %{group: group}} = socket} ->
        {:noreply, push_navigate(socket, to: ~p"/organize/#{group.slug}/settings")}

      {:error, socket} ->
        {:noreply, socket}
    end
  end

  def handle_info({:huddl_changed, _huddl_id}, socket), do: {:noreply, socket}

  defp new_owner(socket, id), do: Enum.find(socket.assigns.new_owners, &(&1.id == id))

  defp transfer(socket, group, new_owner) do
    case Communities.transfer_group_ownership(group, new_owner.user_id,
           actor: socket.assigns.current_user
         ) do
      {:ok, _group} ->
        {:noreply,
         socket
         |> put_flash(:info, "Ownership transferred to #{member_name(new_owner)}.")
         |> push_navigate(to: ~p"/organize/#{group.slug}")}

      {:error, _error} ->
        {:noreply,
         socket
         |> assign(:new_owner, nil)
         |> put_flash(:error, "Ownership could not be transferred. Please try again.")}
    end
  end

  defp soft_delete_all_group_images(group, user) do
    case Huddlz.Communities.list_group_images(group.id, actor: user) do
      {:ok, images} ->
        Enum.each(images, fn image ->
          Huddlz.Communities.soft_delete_group_image(image, actor: user)
        end)

        :ok

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp build_initial_location_data(group) do
    if group.location && group.latitude && group.longitude do
      %{
        display_text: to_string(group.location),
        latitude: group.latitude,
        longitude: group.longitude,
        time_zone: group.time_zone
      }
    else
      nil
    end
  end

  defp public_group?(form),
    do: Phoenix.HTML.Form.normalize_value("checkbox", form[:is_public].value)

  defp visibility_changed?(saved_public?, selected_public?),
    do: saved_public? != selected_public?

  defp visibility_label(true), do: "Public"
  defp visibility_label(false), do: "Private"

  defp visibility_value(true), do: "public"
  defp visibility_value(false), do: "private"

  defp visibility_description(true),
    do: "Anyone can find and join this group. Its public huddlz are visible without signing in."

  defp visibility_description(false),
    do: "Only members can see this group and its huddlz."

  defp visibility_consequence(true, false),
    do:
      "When you save, this group and all existing huddlz will leave public discovery. Current members keep their memberships."

  defp visibility_consequence(false, true),
    do:
      "When you save, this group and otherwise-public huddlz will become discoverable again. Current members keep their memberships."
end
