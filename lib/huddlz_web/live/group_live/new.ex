defmodule HuddlzWeb.GroupLive.New do
  @moduledoc """
  LiveView for creating a new group.
  """
  use HuddlzWeb, :live_view

  import HuddlzWeb.Components.UploadComponents

  import HuddlzWeb.HuddlLive.FormHelpers,
    only: [
      group_location_field: 1,
      inject_group_location_param: 2,
      put_group_location: 2,
      mark_untouched_group_location: 2
    ]

  alias Huddlz.Communities.Group
  alias HuddlzWeb.Layouts
  alias HuddlzWeb.Live.Helpers.ImageUploadPipeline

  on_mount {HuddlzWeb.LiveUserAuth, :live_user_required}
  on_mount {HuddlzWeb.LiveUserAuth, :app}
  on_mount {HuddlzWeb.LiveUserAuth, :confirmed_user_required}

  @impl true
  def mount(_params, _session, socket) do
    if Ash.can?({Group, :create_group}, socket.assigns.current_user) do
      form =
        AshPhoenix.Form.for_create(Group, :create_group,
          actor: socket.assigns.current_user,
          forms: [auto?: true],
          transform_errors: &in_their_words/2
        )

      {:ok,
       socket
       |> assign(:form, to_form(form))
       |> assign(:page_title, "Create a group")
       |> assign(:selected_location_data, nil)
       |> ImageUploadPipeline.allow_cover(:group_image)}
    else
      {:ok,
       socket
       |> put_flash(:error, "You need to be logged in to create groups")
       |> redirect(to: ~p"/discover?#{[scope: "groups"]}")}
    end
  end

  # The page has no field for the web address, which comes from the name.
  defp in_their_words(_source, %{field: :slug}),
    do: {:name, "This name's web address isn't available. Try a different name.", []}

  # Typing a city isn't enough: the one picked from the list brings its time zone.
  defp in_their_words(_source, %Ash.Error.Changes.Required{field: :location}),
    do: {:location, "Pick your city from the list.", []}

  defp in_their_words(_source, error), do: error

  @impl true
  def handle_async(:prepare_cover, result, socket),
    do: {:noreply, ImageUploadPipeline.finish(socket, result)}

  @impl true
  def handle_event("validate", %{"form" => params}, socket) do
    params = mark_untouched_group_location(params, socket.assigns.selected_location_data)

    form =
      socket.assigns.form.source
      |> AshPhoenix.Form.validate(params)

    {:noreply,
     socket
     |> assign(:form, to_form(form))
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
  def handle_event("save", params, socket) do
    form_params = Map.get(params, "form", params)

    params_with_owner =
      form_params
      |> Map.put("owner_id", socket.assigns.current_user.id)
      |> inject_group_location_param(socket.assigns.selected_location_data)

    case ImageUploadPipeline.submit_with_cover(socket, params_with_owner) do
      {:ok, group} ->
        {:noreply,
         socket
         |> put_flash(:info, "Your group is ready.")
         |> redirect(to: ~p"/groups/#{group.slug}")}

      refused ->
        {:noreply, ImageUploadPipeline.save_failed(socket, refused, "group-form")}
    end
  end

  @impl true
  def handle_info({:location_selected, "group-location", place}, socket),
    do: {:noreply, put_group_location(socket, place)}

  def handle_info({:location_cleared, "group-location"}, socket),
    do: {:noreply, put_group_location(socket, nil)}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      unread_notification_count={@unread_notification_count}
      sidebar_owned_groups={@sidebar_owned_groups}
      active="groups"
    >
      <.page_head title="Create a group">
        A group is where your huddlz live. Name it, say where it meets, and you're ready for your first huddl.
      </.page_head>

      <.form for={@form} id="group-form" phx-change="validate" phx-submit="save">
        <div class="panel">
          <.panel_head title="The basics" />
          <div class="form-grid">
            <.input
              field={@form[:name]}
              label="Group name"
              placeholder="e.g. Phoenix Elixir Meetup"
              autocomplete="off"
              help="3–100 characters."
            />
            <div id="group-slug-preview" class="form-row">
              <div class="form-help">
                Web address: {url(~p"/groups/#{@form[:slug].value || "..."}")}
              </div>
            </div>
            <.textarea
              field={@form[:description]}
              label="Description"
              placeholder="Tell people what your group is about, what huddlz to expect, and who should join."
              help="Up to 5,000 characters."
            />
            <.group_location_field
              form={@form}
              selected={@selected_location_data}
              placeholder="Search for a city"
            />
          </div>
        </div>

        <div class="panel">
          <.panel_head
            title="Cover image"
            sub="Optional. Shown on the group card and at the top of the group page."
          />
          <.cover_upload
            id="group-cover-upload"
            upload={@uploads.group_image}
            image_url={@pending_preview_url}
            caption="Image uploaded · ready to publish."
            processing?={@upload_processing}
            image_error={@image_error}
            optional
          >
            <:actions>
              <.cover_slot_button phx-click="cancel_pending_image">Remove</.cover_slot_button>
            </:actions>
          </.cover_upload>
          <.button
            :if={@image_error && @pending_image_id}
            variant={:muted}
            type="button"
            phx-click="cancel_pending_image"
          >
            Discard cover
          </.button>
        </div>

        <div class="panel">
          <.panel_head
            title="Visibility"
            sub="Public groups are findable in Discover. Private groups are only visible to members."
          />
          <div class="settings-list row-list pref-list">
            <div class="row">
              <div>
                <label class="row-title" for={@form[:is_public].id}>Public group</label>
                <div class="row-desc">
                  <%= if Phoenix.HTML.Form.normalize_value("checkbox", @form[:is_public].value) do %>
                    Anyone can find and join this group, and see its huddlz without signing in.
                  <% else %>
                    Only people you invite can find and join this group, and see its huddlz.
                  <% end %>
                </div>
              </div>
              <.toggle
                field={@form[:is_public]}
                label="Public group"
                show_state_text
                labelled_externally
              />
            </div>
          </div>
        </div>

        <div class="form-foot is-flush">
          <.button variant={:primary} type="submit" phx-disable-with="Creating…">
            Create group
          </.button>
          <.button variant={:secondary} navigate={~p"/groups"}>Cancel</.button>
        </div>
      </.form>
    </Layouts.app>
    """
  end
end
