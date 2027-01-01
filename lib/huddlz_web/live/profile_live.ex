defmodule HuddlzWeb.ProfileLive do
  @moduledoc """
  LiveView for viewing and editing user profile settings.
  """
  use HuddlzWeb, :live_view

  require Logger

  import HuddlzWeb.Components.Input, only: [input: 1, toggle: 1]
  import HuddlzWeb.Components.RulesCheckAgreement
  import HuddlzWeb.Components.UploadComponents, only: [crop_sheet: 1]

  alias Huddlz.Accounts
  alias Huddlz.Accounts.EmailChange
  alias Huddlz.Accounts.User
  alias Huddlz.Storage.ProfilePictures
  alias HuddlzWeb.AuthFormErrors
  alias HuddlzWeb.Avatar
  alias HuddlzWeb.FormFocus
  alias HuddlzWeb.Layouts
  alias HuddlzWeb.Live.Helpers.UploadHelpers
  alias Phoenix.LiveView.JS

  on_mount {HuddlzWeb.LiveUserAuth, :live_user_required}
  on_mount {HuddlzWeb.LiveUserAuth, :app}

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user

    {:ok,
     socket
     |> assign(:page_title, "Profile")
     |> assign(:form, form(user, :update_display_name))
     |> assign(:email_form, email_form(user))
     |> assign(:password_form, password_form(user))
     |> assign(:password_input_reset_generation, 0)
     |> assign(:check_form, check_form(user))
     |> assign(:check_saves, 0)
     |> assign(:check_failed?, false)
     |> assign(:avatar_error, nil)
     |> assign(:remove_avatar_dialog_open, false)
     |> UploadHelpers.allow_image_upload(:avatar, &handle_upload_progress/3)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      unread_notification_count={@unread_notification_count}
      sidebar_owned_groups={@sidebar_owned_groups}
      active="profile"
    >
      <.page_head title="Profile">
        How you show up in huddlz: your name, photo, and how to reach you.
      </.page_head>

      <div class="settings-stack">
        <div class="panel">
          <.panel_head title="Profile picture" />
          <div
            id="avatar-upload"
            phx-hook="CoverCrop"
            data-upload-name={@uploads.avatar.name}
            data-shape="square"
            data-output-width="800"
          >
            <div class="profile-photo-row">
              <.big_avatar user={@current_user} />
              <div class="profile-photo-actions">
                <div class="profile-photo-buttons">
                  <label for={@uploads.avatar.ref} class="btn-secondary">
                    Upload a photo…
                  </label>
                  <button
                    :if={@current_user.current_profile_picture_url}
                    id="open-remove-avatar-dialog"
                    type="button"
                    class="btn-secondary muted-btn"
                    phx-click={JS.push_focus() |> JS.push("open_remove_avatar_dialog")}
                  >
                    Remove
                  </button>
                </div>
                <p id="avatar-upload-help" class="form-help">JPG, PNG, or WebP · 5 MB max</p>
                <div id="avatar-upload-status" aria-live="polite">
                  <%= for entry <- @uploads.avatar.entries,
                      upload_errors(@uploads.avatar, entry) == [] and entry.progress < 100 do %>
                    <p class="muted" role="status">
                      Uploading {entry.client_name}: {entry.progress}%
                    </p>
                  <% end %>
                </div>
                <div
                  :if={avatar_upload_error_messages(@uploads.avatar, @avatar_error) != []}
                  id="avatar-upload-error"
                  class="form-error"
                  role="alert"
                  aria-live="assertive"
                >
                  <p :for={message <- avatar_upload_error_messages(@uploads.avatar, @avatar_error)}>
                    {message}
                  </p>
                </div>
              </div>
            </div>
            <form id="avatar-form" phx-change="validate_avatar" class="hidden">
              <.live_file_input
                upload={@uploads.avatar}
                aria-describedby="avatar-upload-help avatar-upload-error"
                aria-invalid={
                  avatar_upload_error_messages(@uploads.avatar, @avatar_error) != [] && "true"
                }
              />
            </form>
            <.crop_sheet id="avatar-upload" title="Crop your photo" shape="square" />
          </div>
        </div>

        <.form
          :if={is_nil(@current_user.confirmed_at) and is_nil(@impersonation)}
          for={%{}}
          id="profile-resend-confirmation"
          action={~p"/account/confirmation/resend"}
          method="post"
        >
          {nil}
        </.form>

        <.form for={@form} id="profile-form" phx-submit="save" phx-change="validate">
          <div class="panel">
            <.panel_head title="Account information" />
            <div class="form-grid">
              <div class="form-row">
                <label class="form-label">Email</label>
                <div class="email-row">
                  <div class="form-control read-only">
                    <span>{@current_user.email}</span>
                    <span
                      id="email-confirmation-status"
                      class={["pill", confirmation(@current_user).pill]}
                    >
                      {confirmation(@current_user).label}
                    </span>
                    <span :if={@current_user.role == :admin} class="pill violet">Admin</span>
                  </div>
                  <button
                    :if={is_nil(@current_user.confirmed_at) and is_nil(@impersonation)}
                    type="submit"
                    form="profile-resend-confirmation"
                    class="btn-secondary"
                  >
                    Resend confirmation
                  </button>
                </div>
                <p class="form-help">{confirmation(@current_user).help}</p>
              </div>
              <.input
                field={@form[:display_name]}
                value={form_value(@form, :display_name)}
                label="Display name"
                placeholder="Enter your display name"
                help="Names aren't unique on huddlz. Pick anything you like."
              />
            </div>
            <div class="form-foot">
              <.button variant={:primary} type="submit">Save changes</.button>
            </div>
          </div>
        </.form>

        <section
          :if={is_nil(@impersonation) && @current_user.pending_email_change}
          class="panel"
          aria-label="Pending email change"
        >
          <div class="space-y-4 break-words">
            <h2 class="text-base font-semibold">Pending email change</h2>
            <p>Proposed address: {@current_user.pending_email_change["new_email"]}</p>
            <p :if={EmailChange.active?(@current_user.pending_email_change)}>
              {EmailChange.status(@current_user.pending_email_change)}
            </p>
            <p :if={!EmailChange.active?(@current_user.pending_email_change)}>
              This request has expired. Request a new email change below.
            </p>
            <p>
              Check both inboxes and junk folders. Approval links expire three days after the request.
            </p>
            <div class="flex flex-wrap gap-3">
              <.button
                :if={EmailChange.active?(@current_user.pending_email_change)}
                phx-click="resend_email_change"
                phx-disable-with="Sending…"
              >Resend approval emails</.button>
              <.button phx-click="cancel_email_change" phx-disable-with="Cancelling…">Cancel email change</.button>
            </div>
            <p>
              Your current sign-in address remains {@current_user.email} until both approvals are complete.
            </p>
          </div>
        </section>

        <p :if={@impersonation} class="panel">
          Only the account holder can change sign-in settings.
        </p>

        <.form
          :if={is_nil(@impersonation)}
          for={@email_form}
          id="email-change-form"
          phx-submit="change_email"
          phx-change="validate_email"
        >
          <div class="panel">
            <.panel_head
              title="Change email"
              sub="Both your current and new inboxes must approve the change. If you cannot access both inboxes, you will need to create a new account."
            />
            <div class="form-grid">
              <.input
                field={@email_form[:email]}
                type="text"
                label="New email"
                placeholder="Enter your new email"
                autocomplete="email"
                inputmode="email"
              />
              <.input
                field={@email_form[:current_password]}
                type="password"
                icon="hero-lock-closed"
                label="Confirm current password"
                placeholder="Enter your current password"
                autocomplete="current-password"
              />
            </div>
            <div class="form-foot">
              <.button id="change-email-button" variant={:primary} type="submit">
                Change email
              </.button>
            </div>
          </div>
        </.form>

        <div class="panel">
          <.panel_head
            title="Home location"
            sub="Used to pre-fill the distance filter when you search huddlz nearby."
          />
          <form class="form-row">
            <label class="form-label" for="profile-location-input">Location</label>
            <.live_component
              module={HuddlzWeb.Live.LocationAutocomplete}
              id="profile-location"
              field_name="home_location"
              value={@current_user.home_location}
              latitude={@current_user.home_latitude}
              longitude={@current_user.home_longitude}
              placeholder="e.g. Austin, TX"
            />
          </form>
        </div>

        <%!-- What an open page shows can be out of date by the time it reconnects, and nobody
              agreed to that again. --%>
        <form
          :if={is_nil(@impersonation)}
          id="rules-check-agreement"
          class="panel"
          phx-change="set_rules_check"
          phx-auto-recover="ignore"
        >
          <.panel_head
            title="Checking your messages"
            sub="Before you send an update to people going to a huddl."
          />
          <.rules_check_points id="rules-check-points" />
          <div class="pref-row check-switch">
            <label class="row-title" for={@check_form[:agreed].id}>
              Let an AI read my messages before they're sent
            </label>
            <div class="pref-control">
              <span
                :if={@check_saves > 0 and not @check_failed?}
                id={"rules-check-saved-#{@check_saves}"}
                class="pref-saved"
                role="status"
              >
                Saved
              </span>
              <span :if={@check_failed?} class="pref-failed" role="alert">
                Couldn't save. Try again.
              </span>
              <%!-- Patch the switch on every failed attempt even when its saved value is unchanged. --%>
              <.toggle
                field={@check_form[:agreed]}
                label="Let an AI read my messages before they're sent"
                labelled_externally
                data-save-failure={@check_failed? && @check_saves}
              />
            </div>
          </div>
        </form>

        <.form
          :if={is_nil(@impersonation)}
          for={@password_form}
          id="password-form"
          phx-submit="update_password"
          phx-change="validate_password"
        >
          <div class="panel">
            <.panel_head
              title={if @current_user.hashed_password, do: "Change password", else: "Set password"}
              sub={
                if @current_user.hashed_password,
                  do: "Update your password to keep your account secure.",
                  else: "Set a password to enable password-based sign in."
              }
            />
            <div class="form-grid">
              <.input
                :if={@current_user.hashed_password}
                field={@password_form[:current_password]}
                id={"password-#{@password_input_reset_generation}-current-password"}
                value=""
                type="password"
                icon="hero-lock-closed"
                phx-update="ignore"
                label="Current password"
                placeholder="Enter your current password"
                autocomplete="current-password"
              />
              <.input
                field={@password_form[:password]}
                id={"password-#{@password_input_reset_generation}-password"}
                value=""
                type="password"
                icon="hero-lock-closed"
                phx-update="ignore"
                label="New password"
                placeholder="Enter your new password"
                autocomplete="new-password"
                help="At least 8 characters."
              />
              <.input
                field={@password_form[:password_confirmation]}
                id={"password-#{@password_input_reset_generation}-password-confirmation"}
                value=""
                type="password"
                icon="hero-lock-closed"
                phx-update="ignore"
                label="Confirm new password"
                placeholder="Confirm your new password"
                autocomplete="new-password"
              />
            </div>
            <div class="form-foot">
              <.button variant={:primary} type="submit">
                {if @current_user.hashed_password, do: "Update", else: "Set"} password
              </.button>
            </div>
          </div>
        </.form>

        <.confirm_dialog
          :if={@remove_avatar_dialog_open}
          id="remove-avatar-dialog"
          icon="hero-user-circle"
          eyebrow="Profile picture"
          title="Remove your profile picture?"
          on_cancel="cancel_remove_avatar"
          cancel_id="cancel-remove-avatar"
          cancel_label="Keep picture"
          confirm_id="confirm-remove-avatar"
          confirm_label="Remove picture"
          phx-click="remove_avatar"
          phx-disable-with="Removing…"
        >
          <p>
            Your current picture will be removed. Your <strong>initials will appear instead</strong>
            everywhere your profile is shown.
          </p>
        </.confirm_dialog>
      </div>
    </Layouts.app>
    """
  end

  attr :user, :map, required: true

  defp big_avatar(assigns) do
    ~H"""
    <img
      :if={url = Avatar.picture_url(@user)}
      id="profile-avatar"
      class="big-avatar"
      src={url}
      alt=""
      aria-hidden="true"
    />
    <div :if={!Avatar.picture_url(@user)} id="profile-avatar" class="big-avatar">
      {Avatar.initials(@user)}
    </div>
    """
  end

  # The email row's confirmation status.
  defp confirmation(%{confirmed_at: nil}) do
    %{
      pill: "warn",
      label: "Not confirmed",
      help:
        "We sent a confirmation link to this address. Huddl reminders and group updates wait until it's confirmed."
    }
  end

  defp confirmation(_user),
    do: %{pill: "success", label: "Confirmed", help: "This is the email you use to sign in."}

  defp check_form(user),
    do: to_form(%{"agreed" => User.agreed_to_rules_check?(user)}, as: :rules_check)

  defp avatar_upload_error_messages(upload, avatar_error) do
    entry_errors = Enum.flat_map(upload.entries, &upload_errors(upload, &1))

    (entry_errors ++ upload_errors(upload))
    |> Enum.map(&UploadHelpers.upload_error_to_string/1)
    |> then(&if avatar_error, do: [avatar_error | &1], else: &1)
    |> Enum.uniq()
  end

  defp form_value(form, field) do
    Map.get(form.source.raw_params, to_string(field), form[field].value)
  end

  @impl true
  def handle_event(event, _params, %{assigns: %{impersonation: viewing}} = socket)
      when not is_nil(viewing) and
             event in [
               "validate_password",
               "update_password",
               "validate_email",
               "change_email",
               "resend_email_change",
               "cancel_email_change"
             ] do
    {:noreply, put_flash(socket, :error, "Only the account holder can change sign-in settings.")}
  end

  def handle_event("set_rules_check", %{"rules_check" => %{"agreed" => agreed}}, socket) do
    user = socket.assigns.current_user

    result =
      if agreed == "true",
        do: Accounts.agree_to_rules_check(user, actor: user),
        else: Accounts.withdraw_rules_check_agreement(user, actor: user)

    user =
      case result do
        {:ok, updated} -> %{user | rules_check_agreed_at: updated.rules_check_agreed_at}
        {:error, _error} -> user
      end

    {:noreply,
     socket
     |> assign(:current_user, user)
     |> assign(:check_form, check_form(user))
     |> assign(:check_failed?, match?({:error, _}, result))
     |> update(:check_saves, &(&1 + 1))}
  end

  def handle_event("validate", %{"form" => params}, socket),
    do: {:noreply, validate(socket, :form, params)}

  def handle_event("validate_email", %{"email_change" => params}, socket),
    do: {:noreply, validate(socket, :email_form, params)}

  def handle_event("validate_password", %{"form" => params}, socket),
    do: {:noreply, validate(socket, :password_form, params)}

  def handle_event("save", %{"form" => params}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.form, params: params) do
      {:ok, updated_user} ->
        {:noreply,
         socket
         |> put_flash(:info, "Display name saved.")
         |> assign(:current_user, updated_user)
         |> assign(:form, form(updated_user, :update_display_name))}

      {:error, form} ->
        {:noreply,
         socket
         |> put_flash(:error, "That name can't be saved yet. See what to fix below.")
         |> assign(:form, form)
         |> FormFocus.first_error("profile-form")}
    end
  end

  def handle_event("resend_email_change", _params, socket) do
    case update_email_change(socket, :resend_email_change) do
      {:ok, socket} ->
        {:noreply,
         put_flash(socket, :info, "Approval emails sent. Check your inboxes and junk folders.")}

      {:error, error} ->
        message =
          error
          |> Ash.Error.to_error_class()
          |> Map.get(:errors, [])
          |> Enum.find_value(
            "Approval emails could not be sent. Please try again.",
            &Map.get(&1, :message)
          )

        {:noreply, put_flash(socket, :error, message)}
    end
  end

  def handle_event("cancel_email_change", _params, socket) do
    case update_email_change(socket, :cancel_email_change) do
      {:ok, socket} ->
        {:noreply, put_flash(socket, :info, "Email change cancelled")}

      {:error, _} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "This email-change request is no longer pending. Reload your profile."
         )}
    end
  end

  def handle_event("change_email", %{"email_change" => params}, socket) do
    case AshPhoenix.Form.submit(socket.assigns.email_form.source, params: params) do
      {:ok, updated_user} ->
        socket = assign_with_picture(socket, updated_user)

        {:noreply,
         socket
         |> clear_flash(:error)
         |> put_flash(:info, "Check both inboxes to approve your email change")
         |> assign(:email_form, email_form(socket.assigns.current_user))}

      {:error, form} ->
        form = AshPhoenix.Form.clear_value(form, :current_password)
        # Clear the secret while keeping feedback visible for the submitted field.
        form = %{form | params: Map.put(form.params, "current_password", "")}

        {:noreply,
         socket
         |> put_flash(:error, "Email could not be updated. Please check the errors below.")
         |> assign(:email_form, to_form(form))
         |> FormFocus.first_error("email-change-form")}
    end
  end

  def handle_event("update_password", %{"form" => params}, socket) do
    socket = update(socket, :password_input_reset_generation, &(&1 + 1))

    case AshPhoenix.Form.submit(socket.assigns.password_form, params: params) do
      {:ok, updated_user} ->
        {:noreply,
         socket
         |> put_flash(:info, "Password changed.")
         |> assign(:current_user, updated_user)
         |> assign(:password_form, password_form(updated_user))}

      {:error, form} ->
        {:noreply,
         socket
         |> put_flash(:error, "Your password wasn't changed. See what to fix below.")
         |> assign(:password_form, form)
         |> FormFocus.first_error("password-form")}
    end
  end

  # A newly chosen picture leaves the last refusal behind.
  def handle_event("validate_avatar", _params, socket) do
    error = if socket.assigns.uploads.avatar.entries == [], do: socket.assigns.avatar_error
    {:noreply, assign(socket, :avatar_error, error)}
  end

  def handle_event("open_remove_avatar_dialog", _params, socket) do
    {:noreply,
     assign(
       socket,
       :remove_avatar_dialog_open,
       !is_nil(socket.assigns.current_user.current_profile_picture_url)
     )}
  end

  def handle_event("cancel_remove_avatar", _params, socket) do
    {:noreply, assign(socket, :remove_avatar_dialog_open, false)}
  end

  def handle_event(
        "remove_avatar",
        _params,
        %{assigns: %{remove_avatar_dialog_open: true}} = socket
      ) do
    user = socket.assigns.current_user
    socket = assign(socket, :remove_avatar_dialog_open, false)

    case Accounts.list_profile_pictures(user.id, actor: user) do
      {:ok, pictures} ->
        Enum.each(pictures, &Accounts.soft_delete_profile_picture(&1, actor: user))

        {:noreply,
         socket |> put_flash(:info, "Profile picture removed") |> assign_with_picture(user)}

      {:error, _} ->
        {:noreply,
         put_flash(socket, :error, "We couldn't remove your picture. Please try again.")}
    end
  end

  def handle_event("remove_avatar", _params, socket), do: {:noreply, socket}

  @nowhere %{display_text: nil, latitude: nil, longitude: nil, time_zone: nil}

  @impl true
  def handle_info({:location_selected, "profile-location", place}, socket),
    do:
      {:noreply,
       save_home(
         socket,
         place,
         "Home location saved.",
         "We couldn't save that location. Please try again."
       )}

  def handle_info({:location_cleared, "profile-location"}, socket),
    do:
      {:noreply,
       save_home(
         socket,
         @nowhere,
         "Home location cleared.",
         "We couldn't clear your location. Please try again."
       )}

  # A name being typed is left alone.
  def handle_info({:account_changed, _id}, %{assigns: %{current_user: user}} = socket) do
    socket = assign(socket, :check_form, check_form(user))

    if socket.assigns.form.params == %{},
      do: {:noreply, assign(socket, :form, form(user, :update_display_name))},
      else: {:noreply, socket}
  end

  defp save_home(socket, place, saved, failed) do
    %{display_text: text, latitude: lat, longitude: lng, time_zone: time_zone} = place
    user = socket.assigns.current_user

    case Accounts.update_home_location(user, text, lat, lng, time_zone, actor: user) do
      {:ok, updated_user} ->
        socket
        |> clear_flash(:error)
        |> put_flash(:info, saved)
        |> assign(:current_user, updated_user)

      {:error, _} ->
        put_flash(socket, :error, failed)
    end
  end

  defp update_email_change(socket, action) do
    user = socket.assigns.current_user

    user
    |> Ash.Changeset.for_update(action, %{request_id: user.pending_email_change["id"]},
      actor: user
    )
    |> Ash.update()
    |> case do
      {:ok, updated} -> {:ok, assign_with_picture(socket, updated)}
      error -> error
    end
  end

  defp assign_with_picture(socket, user),
    do:
      assign(socket, :current_user, Ash.load!(user, [:current_profile_picture_url], actor: user))

  defp validate(socket, name, params),
    do: update(socket, name, &AshPhoenix.Form.validate(&1, params))

  defp form(user, action, opts \\ []),
    do: user |> AshPhoenix.Form.for_update(action, [actor: user] ++ opts) |> to_form()

  defp email_form(user) do
    form(user, :change_email,
      as: "email_change",
      params: %{"email" => ""},
      post_process_errors: &email_change_error/3
    )
  end

  defp email_change_error(form, path, error) do
    case AuthFormErrors.post_process(form, path, error) do
      {:email, "has already been taken", _vars} ->
        {:email, "That email is already in use.", []}

      processed_error ->
        processed_error
    end
  end

  defp password_form(user) do
    action = if user.hashed_password, do: :change_password, else: :set_password
    form(user, action, post_process_errors: &AuthFormErrors.post_process/3)
  end

  defp handle_upload_progress(:avatar, %{done?: false}, socket), do: {:noreply, socket}

  defp handle_upload_progress(:avatar, entry, socket) do
    user = socket.assigns.current_user

    stored =
      consume_uploaded_entry(socket, entry, fn %{path: path} ->
        {:ok, ProfilePictures.store(path, entry.client_name, entry.client_type, user.id)}
      end)

    with {:ok, metadata} <- stored,
         :ok <- replace_picture(user, entry, metadata) do
      {:noreply,
       socket
       |> put_flash(:info, "Profile picture saved.")
       |> assign(:avatar_error, nil)
       |> assign_with_picture(user)}
    else
      {:error, reason} ->
        {:noreply, assign(socket, :avatar_error, UploadHelpers.format_upload_error(reason))}
    end
  end

  defp replace_picture(user, entry, metadata) do
    attributes =
      metadata
      |> Map.take([:size_bytes, :storage_path, :thumbnail_path])
      |> Map.merge(%{
        filename: entry.client_name,
        content_type: entry.client_type,
        user_id: user.id
      })

    case Accounts.replace_profile_picture(attributes, actor: user) do
      {:ok, _new_picture} ->
        :ok

      {:error, reason} ->
        cleanup_stored_profile_picture(metadata, reason)
        {:error, "We couldn't save that picture. Please try again."}
    end
  end

  defp cleanup_stored_profile_picture(metadata, replacement_error) do
    cleanup_errors =
      [metadata.storage_path, metadata.thumbnail_path]
      |> Enum.map(&ProfilePictures.delete/1)
      |> Enum.reject(&(&1 == :ok))

    if cleanup_errors != [] do
      Logger.error(
        "Failed to clean up profile picture storage after replacement error: " <>
          inspect(%{replacement_error: replacement_error, cleanup_errors: cleanup_errors})
      )
    end
  end
end
