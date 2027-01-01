defmodule HuddlzWeb.HuddlLive.Show do
  @moduledoc """
  LiveView for displaying a huddl's details, RSVP status, and attendee count.
  """
  use HuddlzWeb, :live_view

  import HuddlzWeb.Components.ListingCards, only: [member_count_label: 1]
  import HuddlzWeb.GroupUpdates, only: [follow_group: 2]
  import HuddlzWeb.HuddlLive.Chat, only: [assign_chat: 2, chat: 1, chat_dialog: 1, chat_paused: 1]
  import HuddlzWeb.HuddlLive.CheckedWriting, only: [agreement_dialog: 1]

  import HuddlzWeb.HuddlLive.Updates,
    only: [assign_updates: 2, updates: 1, remove_update_dialog: 1]

  import HuddlzWeb.ReportAccount, only: [person_menu: 1, report_account_dialog: 1]

  alias Huddlz.Accounts.ConfirmationDestination
  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.Group
  alias Huddlz.Communities.GroupMember
  alias Huddlz.Communities.Huddl
  alias Huddlz.Storage.HuddlCoverImages
  alias Huddlz.Storage.HuddlPhotos
  alias Huddlz.Storage.ImageUpload
  alias HuddlzWeb.AuthReturnTo
  alias HuddlzWeb.Avatar
  alias HuddlzWeb.Components.Modal
  alias HuddlzWeb.GroupRole
  alias HuddlzWeb.HuddlLive.{Chat, CheckedWriting, Updates}
  alias HuddlzWeb.HuddlStatus
  alias HuddlzWeb.Layouts
  alias HuddlzWeb.MetaHelpers
  alias HuddlzWeb.ReportAccount

  @going_visible 6

  on_mount {HuddlzWeb.LiveUserAuth, :app}
  on_mount HuddlzWeb.ReportAccount

  on_mount {HuddlzWeb.LiveUserAuth,
            {:participation,
             ~w(rsvp join_waitlist cancel_rsvp leave_waitlist join_group dismiss_join_suggestion upload_photos delete_photo publish_huddl publish_series cancel_huddl delete_huddl) ++
               CheckedWriting.writing_events() ++
               Updates.writing_events() ++ Chat.writing_events()}}

  on_mount CheckedWriting
  on_mount Updates
  on_mount Chat

  @huddl_loads [
    :status,
    :in_series,
    :gallery_visible,
    :updates_visible,
    :update_count,
    :takes_messages,
    :message_count,
    :viewer_organizes_group,
    :rsvp_count,
    :waitlist_count,
    :at_capacity,
    :visible_virtual_link,
    :display_image_url,
    :turnout_total,
    :show_rate,
    :location_name,
    group: [:member_count, :current_image_url],
    creator: [:current_profile_picture_url]
  ]

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    if connected?(socket), do: Phoenix.PubSub.subscribe(Huddlz.PubSub, "huddl:#{id}")

    {:ok,
     socket
     |> assign(:confirming, nil)
     |> assign(:just_joined_group?, false)
     |> assign(:confirming_delete_photo, nil)
     |> assign(:photo_upload_errors, [])
     |> assign(:selected_photo_url, nil)
     |> assign(:cancel_form, to_form(%{"cancellation_reason" => ""}, as: :cancel))
     |> allow_upload(:huddl_photos,
       accept: HuddlPhotos.allowed_extensions(),
       max_entries: 10,
       max_file_size: HuddlPhotos.max_file_size()
     )}
  end

  @impl true
  def handle_params(%{"group_slug" => group_slug, "id" => id}, _, socket) do
    case Communities.get_huddl(id, load: @huddl_loads, actor: socket.assigns.current_user) do
      {:ok, %{group: %{slug: ^group_slug}} = huddl} ->
        ConfirmationDestination.remember(
          socket.assigns.current_user,
          ~p"/groups/#{group_slug}/huddlz/#{id}"
        )

        {:noreply, socket |> follow_group(huddl.group) |> assign_huddl(huddl)}

      _ ->
        not_found!()
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      return_to={@auth_return_to}
      unread_notification_count={@unread_notification_count}
      sidebar_owned_groups={@sidebar_owned_groups}
      active="discover"
    >
      <HuddlzWeb.StructuredData.huddl huddl={@huddl} url={@canonical_url} />
      <div class={["huddl-frame", @can_view_photos && "huddl-frame-photos"]}>
        <div class="huddl-main">
          <section
            :if={@huddl.status == :cancelled && is_binary(@huddl.cancellation_reason)}
            id="cancellation-reason"
            class="organizer-update"
            aria-labelledby="organizer-update-title"
          >
            <div class="organizer-update-icon" aria-hidden="true">
              <.icon name="hero-megaphone" class="size-6" />
            </div>
            <div class="organizer-update-copy">
              <h2 id="organizer-update-title">Important update from the organizer</h2>
              <p>{@huddl.cancellation_reason}</p>
            </div>
          </section>

          <section
            :if={@huddl.previous_starts_at && @huddl.status != :cancelled}
            id="schedule-update"
            class="organizer-update"
            aria-labelledby="schedule-update-title"
          >
            <div class="organizer-update-icon" aria-hidden="true">
              <.icon name="hero-calendar-days" class="size-6" />
            </div>
            <div class="organizer-update-copy">
              <h2 id="schedule-update-title">Rescheduled</h2>
              <p>
                Previously scheduled for <time datetime={DateTime.to_iso8601(previous_start(@huddl))}>{Calendar.strftime(previous_start(@huddl), "%a, %b %-d, %Y · %-I:%M %p %Z")}</time>.
              </p>
            </div>
          </section>

          <.chat_paused :if={@chat_paused?} />

          <section
            :if={@huddl.group.archived_at}
            id="huddl-group-archived"
            class="panel"
            role="status"
          >
            <h2>This group is archived</h2>
            <p>This huddl is preserved as read-only history for group members.</p>
          </section>

          <section
            :if={@can_see_turnout}
            id="huddl-turnout"
            class="turnout"
            aria-labelledby="turnout-title"
          >
            <%= if turnout(@huddl, :turnout_recorded_at) do %>
              <div class="turnout-copy">
                <h2 id="turnout-title">Turnout</h2>
                <ul class="turnout-figures">
                  <li :if={turnout(@huddl, :turnout_in_room)}>
                    {turnout(@huddl, :turnout_in_room)} in the room
                  </li>
                  <li :if={turnout(@huddl, :turnout_on_call)}>
                    {turnout(@huddl, :turnout_on_call)} on the call
                  </li>
                  <li :if={turnout(@huddl, :turnout_in_room) && turnout(@huddl, :turnout_on_call)}>
                    {turnout(@huddl, :turnout_total)} in total
                  </li>
                  <li :if={turnout(@huddl, :show_rate)} class="rate">
                    {turnout(@huddl, :show_rate)}% showed
                  </li>
                </ul>
              </div>
            <% else %>
              <div class="turnout-copy">
                <h2 id="turnout-title">Turnout not recorded</h2>
                <p>Add it from Organize, where past huddlz are reviewed, to get a show rate.</p>
              </div>
              <div class="turnout-actions">
                <.link
                  navigate={~p"/organize/#{@huddl.group.slug}/huddlz?filter=past"}
                  class="btn-secondary"
                >
                  Record it in Organize
                </.link>
              </div>
            <% end %>
          </section>
          <header class={["hero", "huddl-hero", HuddlStatus.hero_class(@huddl.status)]}>
            <div class="hero-media">
              <.cover_image
                :if={@huddl.display_image_url}
                id={"huddl-cover-#{@huddl.id}"}
                class="hero-img"
                image_url={@huddl.display_image_url}
              />
              <div :if={!@huddl.display_image_url} class="hero-fallback" aria-hidden="true">
                <span>{group_initials(@huddl.group.name)}</span>
              </div>
            </div>
            <div class="hero-content">
              <.link
                id="huddl-hero-group"
                navigate={~p"/groups/#{@huddl.group.slug}"}
                class="hero-group"
              >
                <span class="group-mark" aria-hidden="true">
                  {group_initials(@huddl.group.name)}
                </span>
                <span>{@huddl.group.name}</span>
              </.link>
              <span class={["eyebrow", HuddlStatus.eyebrow_class(@huddl.status)]}>
                {hero_eyebrow(@huddl)}
              </span>
              <h1>{@huddl.title}</h1>
              <div class="meta">
                <span :for={{segment, idx} <- Enum.with_index(hero_meta_segments(@huddl))}>
                  <%= if idx > 0 do %>
                    <span class="meta-sep">·</span>
                  <% end %>
                  <span>{segment}</span>
                </span>
              </div>
            </div>
          </header>

          <div class="huddl-intro prose">
            <%= if @huddl.description do %>
              <p :for={paragraph <- description_paragraphs(@huddl.description)}>{paragraph}</p>
            <% else %>
              <p>No description provided.</p>
            <% end %>
          </div>

          <.updates
            huddl={@huddl}
            updates={@updates}
            form={@update_form}
            sending?={@sending_update?}
            attendance={@attendance}
            current_user={@current_user}
          />

          <.chat
            huddl={@huddl}
            messages={@messages}
            earlier?={@earlier_messages?}
            form={@message_form}
            sending?={@sending_message?}
            paused?={@chat_paused?}
            current_user={@current_user}
            return_to={@auth_return_to}
          />

          <section :if={@can_view_photos} class="huddl-photos">
            <div class="photo-heading">
              <h2>Photos <span class="photo-count">{@photo_count}</span></h2>
              <p>Shared by the people who were here.</p>
            </div>

            <p :if={@photo_count == 0} class="huddl-photos-empty">
              {if @can_change_photos,
                do: "No photos yet — be the first to share one!",
                else: "No photos were shared."}
            </p>

            <form
              :if={@can_change_photos}
              id="huddl-photo-upload-form"
              phx-submit="upload_photos"
              phx-change="validate_photos"
            >
              <label for={@uploads.huddl_photos.ref} class="sr-only">Photos</label>
              <.live_file_input upload={@uploads.huddl_photos} class="hidden" />

              <div class="upload-zone" phx-drop-target={@uploads.huddl_photos.ref}>
                <.icon name="hero-photo" class="size-6 text-[var(--accent)]" />
                <span class="upload-prompt">Drop photos here</span>
                <.button
                  type="button"
                  id="browse-photos"
                  variant={:secondary}
                  phx-click={JS.dispatch("click", to: "##{@uploads.huddl_photos.ref}")}
                >Browse photos</.button>
                <div class="upload-meta muted">JPG, PNG, WebP · 5 MB max · up to 10 photos</div>
              </div>

              <div :for={entry <- @uploads.huddl_photos.entries} class="photo-upload-entry">
                <figure>
                  <.live_img_preview entry={entry} />
                </figure>
                <div class="photo-upload-info">
                  <span class="photo-filename">{entry.client_name}</span>
                  <span class="muted">{if entry.progress == 0,
                    do: "Ready to upload",
                    else: "#{entry.progress}% uploaded"}</span>
                  <progress
                    aria-label={"Upload progress for #{entry.client_name}"}
                    value={entry.progress}
                    max="100"
                  >{entry.progress}%</progress>
                </div>
                <button
                  type="button"
                  class="photo-upload-remove"
                  aria-label={"Remove #{entry.client_name}"}
                  phx-click="cancel_photo_upload"
                  phx-value-ref={entry.ref}
                >
                  <.icon name="hero-x-mark" class="size-4" />
                </button>
                <p :for={err <- upload_errors(@uploads.huddl_photos, entry)} class="upload-error">
                  {photo_upload_error_to_string(err)}
                </p>
              </div>

              <p :for={message <- @photo_upload_errors} class="upload-error" role="alert">
                {message}
              </p>
              <p :for={err <- upload_errors(@uploads.huddl_photos)} class="upload-error">
                {photo_upload_error_to_string(err)}
              </p>

              <.button
                :if={@uploads.huddl_photos.entries != []}
                type="submit"
                variant={:primary}
                phx-disable-with="Uploading…"
              >
                Upload photos
              </.button>
            </form>

            <div id="huddl-photos-grid" phx-update="stream" class="photos-grid">
              <div :for={{dom_id, photo} <- @streams.huddl_photos} id={dom_id} class="photo-tile">
                <button
                  type="button"
                  id={"view-photo-#{photo.id}"}
                  class="photo-open"
                  phx-click={JS.push_focus() |> JS.push("view_photo")}
                  phx-value-url={HuddlPhotos.url(photo.storage_path)}
                  aria-label="View photo"
                >
                  <img src={HuddlPhotos.url(photo.thumbnail_path)} alt="" loading="lazy" />
                </button>
                <span class="photo-credit">{photo.uploader.display_name || "Member"}</span>
                <button
                  :if={
                    @can_change_photos &&
                      (photo.uploader_id == @current_user.id || @huddl.viewer_organizes_group)
                  }
                  type="button"
                  id={"delete-photo-#{photo.id}"}
                  class="photo-delete"
                  phx-click={JS.push_focus() |> JS.push("confirm_delete_photo")}
                  phx-value-id={photo.id}
                  aria-label="Delete photo"
                >
                  <.icon name="hero-trash" class="size-4" />
                </button>
              </div>
            </div>
          </section>
        </div>

        <aside class="huddl-side">
          <div id="huddl-group" class="huddl-side-section huddl-side-lead">
            <h3>Hosted by</h3>
            <.link id="huddl-group-link" navigate={~p"/groups/#{@huddl.group.slug}"} class="group-row">
              <.group_cover group={@huddl.group} id="huddl-group-cover" variant={:thumb} />
              <span class="group-row-copy">
                <span class="group-row-name">{@huddl.group.name}</span>
                <span class="group-row-meta">{group_meta(@huddl.group)}</span>
              </span>
              <.icon name="hero-chevron-right" class="size-4 group-row-chevron" />
            </.link>
            <div :if={@group_membership == :joinable} class="group-row-actions">
              <.button
                variant={:secondary}
                id="huddl-group-join"
                phx-click="join_group"
                phx-disable-with="Joining..."
              >
                Join group
              </.button>
            </div>
            <div
              :if={@group_membership in [:owner, :organizer, :member]}
              class="group-row-actions"
            >
              <.pill
                id="huddl-group-member"
                variant={if @group_membership == :member, do: :default, else: :sun}
              >
                {GroupRole.label(@group_membership)}
              </.pill>
            </div>
            <div class="creator-row">
              <span class="muted">Organized by</span>
              <.avatar user={@huddl.creator} size={:sm} />
              <span>{@huddl.creator.display_name || @huddl.creator.email}</span>
              <.person_menu
                :if={
                  ReportAccount.offer?(
                    @current_user,
                    @huddl.creator.id,
                    User.suspended?(@huddl.creator)
                  )
                }
                id={"creator-menu-#{@huddl.creator.id}"}
                name={@huddl.creator.display_name}
                user_id={@huddl.creator.id}
                source={{:huddl, @huddl.id}}
                class="creator-menu"
              />
            </div>
          </div>

          <h3>RSVP</h3>

          <ul class="facts">
            <li>
              <.stroke_icon name="clock" aria-hidden="true" />
              <div>
                <div class="label">When</div>
                <div id="huddl-schedule-fact" class="value">
                  {HuddlzWeb.HuddlSchedule.format_range(@huddl)}
                </div>
              </div>
            </li>

            <li :if={@huddl.event_type in [:in_person, :hybrid] && @huddl.physical_location}>
              <.stroke_icon name="place" aria-hidden="true" />
              <div>
                <div class="label">Where</div>
                <div class="value">
                  <span
                    :if={@huddl.location_name not in [nil, @huddl.physical_location]}
                    class="block"
                  >
                    {@huddl.location_name}
                  </span>
                  <span class="whitespace-pre-line">{@huddl.physical_location}</span>
                  <a
                    class="map-link"
                    href={HuddlzWeb.MapLink.url(@huddl)}
                    target="_blank"
                    rel="noopener noreferrer"
                  >
                    <.icon name="hero-map-pin" class="size-3.5 shrink-0" />
                    <span>View on map</span>
                  </a>
                </div>
              </div>
            </li>

            <li
              :if={
                @huddl.event_type in [:in_person, :hybrid] && @huddl.physical_location &&
                  HuddlzWeb.MapLink.embed_url(@huddl)
              }
              class="facts-map"
            >
              <iframe
                src={HuddlzWeb.MapLink.embed_url(@huddl)}
                title={"Map of " <> first_line(@huddl.physical_location)}
                loading="lazy"
                referrerpolicy="no-referrer-when-downgrade"
                allowfullscreen
              ></iframe>
            </li>

            <li :if={@huddl.event_type in [:virtual, :hybrid]}>
              <.stroke_icon name="video" aria-hidden="true" />
              <div>
                <div class="label">Online</div>
                <div class="value">
                  <%= cond do %>
                    <% @huddl.status in [:completed, :cancelled] -> %>
                      <span class="muted">Link expired</span>
                    <% @huddl.status == :draft -> %>
                      <span class="muted">The link appears once this is published</span>
                    <% @attendance == :attending and @huddl.visible_virtual_link -> %>
                      <span class="muted">Your link is below</span>
                    <% @huddl.visible_virtual_link -> %>
                      <a
                        class="virtual-link-text"
                        href={@huddl.visible_virtual_link}
                        target="_blank"
                        rel="noopener noreferrer"
                      >
                        Join online
                      </a>
                    <% @attendance == :waitlisted -> %>
                      <span class="muted">
                        The link appears once you have a spot
                      </span>
                    <% @current_user -> %>
                      <span class="muted">RSVP to see the link</span>
                    <% true -> %>
                      <span class="muted">Sign in and RSVP to see the link</span>
                  <% end %>
                </div>
              </div>
            </li>

            <li :if={@huddl.status != :cancelled}>
              <.stroke_icon name="people" aria-hidden="true" />
              <div>
                <div class="label">{capacity_fact_label(@huddl)}</div>
                <div class="value">{format_fact_capacity(@huddl)}</div>
              </div>
            </li>
          </ul>

          <div
            :if={@huddl.max_attendees && @huddl.status != :cancelled}
            class={["bar", capacity_bar_class(@huddl)]}
          >
            <span style={"width:#{capacity_percent(@huddl)}%"}></span>
          </div>

          <div class="rsvp-state" data-dock={dock_rsvp?(@huddl)}>
            {render_rsvp_state(assigns)}
            <button
              :if={dock_rsvp?(@huddl)}
              type="button"
              id="huddl-rsvp-share"
              class="rsvp-dock-share"
              aria-label="Share this huddl"
              phx-click={JS.push_focus() |> Modal.show_modal("share-huddl-modal")}
            >
              <.icon name="hero-share" class="size-5" />
            </button>
          </div>

          <div
            :if={
              @can_edit_huddl || @can_copy_huddl || @can_publish_huddl || @can_cancel_huddl ||
                @can_delete_huddl
            }
            class="huddl-side-section"
          >
            <h3>Organize</h3>
            <div class="side-actions">
              <.button
                :if={@can_publish_huddl && @huddl.in_series}
                id="publish-series"
                variant={:primary}
                phx-click="publish_series"
                phx-disable-with="Publishing…"
              >
                Publish all dates
              </.button>
              <.button
                :if={@can_publish_huddl}
                id="publish-huddl"
                variant={if @huddl.in_series, do: :secondary, else: :primary}
                phx-click="publish_huddl"
                phx-disable-with="Publishing…"
              >
                {if @huddl.in_series, do: "Publish this date", else: "Publish huddl"}
              </.button>
              <.button
                :if={@can_edit_huddl}
                variant={:secondary}
                navigate={~p"/groups/#{@huddl.group.slug}/huddlz/#{@huddl.id}/edit"}
              >
                Edit huddl
              </.button>
              <.button
                :if={@can_copy_huddl}
                id="copy-huddl"
                variant={:secondary}
                navigate={~p"/groups/#{@huddl.group.slug}/huddlz/new?#{[copy: @huddl.id]}"}
              >
                <.icon name="hero-document-duplicate" class="size-4" /> Copy huddl
              </.button>
              <.button
                :if={@can_cancel_huddl}
                variant={:destructive}
                id="open-cancel-huddl-modal"
                phx-click={JS.push_focus() |> JS.push("confirm_cancel_huddl")}
              >
                Cancel huddl
              </.button>
              <.button
                :if={@can_delete_huddl}
                variant={:destructive}
                id="open-delete-huddl-modal"
                phx-click={JS.push_focus() |> JS.push("confirm_delete_huddl")}
              >
                Delete huddl
              </.button>
            </div>
          </div>

          <div
            :if={@join_suggestion == :suggest}
            id="huddl-join-suggestion"
            class="join-suggestion"
            role="region"
            aria-label="Join the group"
          >
            <p>
              <span class="join-suggestion-lead">{suggestion_lead(@attendance)}</span>
              Join {@huddl.group.name} to hear about their next huddlz.
            </p>
            <div class="join-suggestion-actions">
              <.button
                variant={:secondary}
                id="huddl-suggestion-join"
                phx-click="join_group"
                phx-disable-with="Joining..."
              >
                Join group
              </.button>
              <.button
                variant={:muted}
                id="huddl-suggestion-dismiss"
                phx-click="dismiss_join_suggestion"
                phx-disable-with="Not now"
              >
                Not now
              </.button>
            </div>
          </div>
          <div
            :if={@join_suggestion == :joined}
            id="huddl-join-suggestion-joined"
            class="join-suggestion"
          >
            <div class="join-suggestion-actions">
              <.pill variant={:sun}>Member</.pill>
              <span id="huddl-suggestion-joined-note" class="pref-saved" role="status">Joined</span>
            </div>
          </div>

          <div :if={@huddl.status != :cancelled} id="huddl-going" class="huddl-side-section">
            <h3>{going_heading(@huddl)}</h3>
            <%= cond do %>
              <% @huddl.rsvp_count == 0 -> %>
                <p class="going-locked">No one yet.</p>
              <% @can_view_going -> %>
                <ul id="going-list" class="going-list" phx-update="stream">
                  <li :for={{dom_id, person} <- @streams.going} id={dom_id}>
                    <span class={["member-mark", mark_variant(person.user_id)]} aria-hidden="true">
                      <%= if person.picture_url do %>
                        <img src={person.picture_url} alt="" />
                      <% else %>
                        {Avatar.initials(person) || "?"}
                      <% end %>
                    </span>
                    <span class="going-name">{person.display_name}</span>
                    <span :if={person.user_id == @current_user.id} class="going-you">You</span>
                    <.person_menu
                      :if={
                        ReportAccount.offer?(@current_user, person.user_id, person.account_suspended)
                      }
                      id={"going-menu-#{person.user_id}"}
                      name={person.display_name}
                      user_id={person.user_id}
                      source={{:huddl, @huddl.id}}
                      class="going-menu"
                    />
                  </li>
                </ul>
                <button
                  :if={@going_count > @going_visible}
                  type="button"
                  class="going-more"
                  phx-click="toggle_going"
                >
                  {if @going_expanded, do: "Show fewer", else: "Show all #{@going_count}"}
                </button>
              <% true -> %>
                <p class="going-locked">{going_locked_copy(@huddl, @current_user)}</p>
            <% end %>
          </div>

          <div :if={@huddl.status != :draft} class="huddl-side-section">
            <h3>Share</h3>
            <.share_actions
              id="share-huddl-modal"
              url={@meta.url}
              title={@page_title}
              text={@meta.title}
              public?={not is_nil(@canonical_url)}
            />
          </div>
        </aside>
      </div>

      <.share_modal id="share-huddl-modal" url={@meta.url} label="huddl" />
      <.report_account_dialog :if={@report} report={@report} />
      <.agreement_dialog :if={@asking_to_agree} return_focus={@asking_to_agree} />
      <.remove_update_dialog :if={@removing_update} update={@removing_update} />
      <.chat_dialog :if={@message_dialog} dialog={@message_dialog} current_user={@current_user} />

      <.confirm_dialog
        :if={@confirming == :delete}
        id="delete-huddl-modal"
        eyebrow="Permanent action"
        title="Delete this huddl?"
        on_cancel="cancel_delete_huddl"
        cancel_id="cancel-delete-huddl"
        cancel_label="Keep huddl"
        confirm_id="confirm-delete-huddl"
        confirm_label="Delete huddl"
        phx-click="delete_huddl"
        phx-disable-with="Deleting…"
      >
        <p :if={@huddl.status == :draft}>
          <strong>{@huddl.title}</strong> will be permanently deleted. It was never
          published, so nobody is told.
        </p>
        <p :if={@huddl.status != :draft}>
          <strong>{@huddl.title}</strong> will be permanently deleted. All RSVPs will be
          cancelled, and everyone who RSVPd will be notified.
        </p>
        <p :if={@huddl.in_series} class="delete-confirm-series-note">
          This deletes only the selected occurrence. Other occurrences in the recurring
          series will remain.
        </p>
      </.confirm_dialog>

      <.confirm_dialog
        :if={@confirming == :give_up_spot}
        id="give-up-spot-modal"
        title="Give up your spot?"
        on_cancel="keep_spot"
        cancel_label="Keep my spot"
        confirm_label="Yes, give up my spot"
        phx-click="cancel_rsvp"
        phx-disable-with="Cancelling..."
      >
        <p>This huddl is full, so you may not get your spot back.</p>
      </.confirm_dialog>

      <.confirm_dialog
        :if={@confirming == :leave_waitlist}
        id="leave-waitlist-modal"
        title="Leave the waitlist?"
        on_cancel="keep_spot"
        cancel_label="Stay on the waitlist"
        confirm_label="Yes, leave the waitlist"
        phx-click="leave_waitlist"
        phx-disable-with="Leaving..."
      >
        <p>You'll lose your place in line. If you join again, you'll start at the end.</p>
      </.confirm_dialog>

      <.confirm_dialog
        :if={@confirming == :cancel}
        id="cancel-huddl-modal"
        eyebrow="Attendees will be notified"
        title="Cancel this huddl?"
        on_cancel="cancel_cancel_huddl"
      >
        <p>
          <strong>{@huddl.title}</strong> stays on people's calendars, marked as cancelled.
        </p>
        <:details>
          <.form for={@cancel_form} id="cancel-huddl-form" phx-submit="cancel_huddl">
            <.textarea
              field={@cancel_form[:cancellation_reason]}
              label="Explanation (optional)"
              placeholder="Share a brief reason with attendees."
            />
            <div class="delete-confirm-actions">
              <.button
                variant={:muted}
                id="keep-published-huddl"
                type="button"
                phx-click="cancel_cancel_huddl"
              >
                Keep huddl
              </.button>
              <.button
                variant={:destructive}
                id="confirm-cancel-huddl"
                type="submit"
                phx-disable-with="Cancelling…"
              >
                Cancel huddl
              </.button>
            </div>
          </.form>
        </:details>
      </.confirm_dialog>

      <.confirm_dialog
        :if={@confirming_delete_photo}
        id="delete-photo-modal"
        return_focus={"#delete-photo-#{@confirming_delete_photo.id}"}
        eyebrow="Permanent action"
        title="Delete this photo?"
        on_cancel="cancel_delete_photo"
        cancel_id="cancel-delete-photo"
        cancel_label="Keep photo"
        confirm_id="confirm-delete-photo"
        confirm_label="Delete photo"
        phx-click="delete_photo"
        phx-disable-with="Deleting…"
      >
        <p>This photo will be permanently deleted.</p>
        <:details>
          <figure class="photo-delete-preview">
            <img src={@confirming_delete_photo.thumbnail_url} alt={@confirming_delete_photo.filename} />
            <figcaption>Shared by {@confirming_delete_photo.uploader_name}</figcaption>
          </figure>
        </:details>
      </.confirm_dialog>

      <.modal
        :if={@selected_photo_url}
        id="photo-lightbox"
        show
        on_cancel={JS.push("close_photo")}
        class="w-full max-w-4xl"
      >
        <h2 id="photo-lightbox-title" class="sr-only">Photo</h2>
        <div class="photo-lightbox-content" phx-window-keydown="navigate_photo">
          <img
            src={@selected_photo_url}
            alt={@photo_details[@selected_photo_url].filename}
            class="lightbox-image"
          />
          <button
            :if={length(@photo_urls) > 1}
            type="button"
            class="lightbox-nav lightbox-nav-prev"
            phx-click="prev_photo"
            aria-label="Previous photo"
          >
            <.icon name="hero-chevron-left" class="size-5" />
          </button>
          <button
            :if={length(@photo_urls) > 1}
            type="button"
            class="lightbox-nav lightbox-nav-next"
            phx-click="next_photo"
            aria-label="Next photo"
          >
            <.icon name="hero-chevron-right" class="size-5" />
          </button>
        </div>
        <div class="lightbox-actions">
          <div class="lightbox-caption" aria-live="polite" aria-atomic="true">
            <span id="photo-position">{photo_position(@photo_urls, @selected_photo_url)} of {@photo_count}</span>
            <span>Shared by {@photo_details[@selected_photo_url].uploader_name}</span>
          </div>
          <.button variant={:muted} phx-click="close_photo">
            Close
          </.button>
        </div>
      </.modal>
    </Layouts.app>
    """
  end

  defp render_rsvp_state(%{huddl: %{status: status}} = assigns)
       when status in [:draft, :completed, :cancelled] do
    ~H"""
    <div class={["rsvp-banner", HuddlStatus.banner_class(@huddl.status)]}>
      <.stroke_icon
        name={if @huddl.status in [:draft, :cancelled], do: "cross", else: "check"}
        size="16"
        stroke="2"
        aria-hidden="true"
      />
      <span>{HuddlStatus.banner_text(@huddl.status)}</span>
    </div>
    """
  end

  defp render_rsvp_state(%{current_user: nil} = assigns) do
    ~H"""
    <.button
      variant={:primary}
      navigate={AuthReturnTo.path(~p"/sign-in", @auth_return_to)}
      class="rsvp-cta"
    >
      Sign in to RSVP
    </.button>
    """
  end

  defp render_rsvp_state(%{current_user: %{confirmed_at: nil}} = assigns) do
    ~H"""
    <Layouts.confirmation_required action="RSVP" />
    """
  end

  defp render_rsvp_state(%{attendance: :attending} = assigns) do
    ~H"""
    <div class="rsvp-banner sun">
      <.stroke_icon name="check" size="16" stroke="2" aria-hidden="true" />
      <span>You're attending</span>
    </div>
    <a
      :if={@huddl.visible_virtual_link}
      class="btn-secondary virtual-link"
      href={@huddl.visible_virtual_link}
      target="_blank"
      rel="noopener noreferrer"
    >
      <.stroke_icon name="video" size="14" aria-hidden="true" /> Join online
    </a>
    <.button
      variant={:muted}
      phx-click={
        if @huddl.at_capacity,
          do: JS.push_focus() |> JS.push("confirm_give_up_spot"),
          else: "cancel_rsvp"
      }
      phx-disable-with="Cancelling..."
      class="rsvp-cta"
    >
      Cancel RSVP
    </.button>
    """
  end

  defp render_rsvp_state(%{attendance: :waitlisted} = assigns) do
    ~H"""
    <div class="rsvp-banner warn">
      <.stroke_icon name="waiting" size="16" stroke="2" aria-hidden="true" />
      <span>On waitlist · #{@waitlist_position} of {@huddl.waitlist_count}</span>
    </div>
    <.button
      variant={:muted}
      phx-click={JS.push_focus() |> JS.push("confirm_leave_waitlist")}
      class="rsvp-cta"
    >
      Leave waitlist
    </.button>
    """
  end

  defp render_rsvp_state(assigns) do
    if assigns.huddl.at_capacity do
      ~H"""
      <div class="rsvp-banner warn">
        <.stroke_icon name="waiting" size="16" stroke="2" aria-hidden="true" />
        <span>This huddl is full</span>
      </div>
      <.button
        variant={:primary}
        phx-click="join_waitlist"
        phx-disable-with="Joining waitlist..."
        class="rsvp-cta"
      >
        Join waitlist
      </.button>
      """
    else
      ~H"""
      <.button
        variant={:primary}
        phx-click="rsvp"
        phx-disable-with="RSVPing..."
        class="rsvp-cta"
      >
        RSVP to this huddl
      </.button>
      <div :if={@huddl.event_type in [:virtual, :hybrid]} class="virtual-hint">
        <.stroke_icon name="video" size="14" aria-hidden="true" />
        <span>Online link visible after you RSVP.</span>
      </div>
      """
    end
  end

  # On phones the RSVP block is pinned to the bottom edge, but only while
  # there is something to do: a finished, cancelled or draft huddl shows a
  # status banner that can stay in the aside.
  defp dock_rsvp?(%{status: status}) when status in [:draft, :completed, :cancelled], do: nil
  defp dock_rsvp?(_huddl), do: true

  defp upload_one_photo(path, entry, huddl_id, user) do
    case HuddlPhotos.store(path, entry.client_name, entry.client_type, huddl_id) do
      {:ok, metadata} -> create_huddl_photo_record(metadata, entry, huddl_id, user)
      {:error, reason} -> {:ok, {:error, {entry.client_name, reason}}}
    end
  end

  defp create_huddl_photo_record(metadata, entry, huddl_id, user) do
    attrs = %{
      filename: entry.client_name,
      content_type: entry.client_type,
      size_bytes: metadata.size_bytes,
      storage_path: metadata.storage_path,
      thumbnail_path: metadata.thumbnail_path,
      huddl_id: huddl_id
    }

    case Communities.create_huddl_photo(attrs, actor: user) do
      {:ok, photo} ->
        {:ok, {:ok, photo}}

      {:error, reason} ->
        # store/4 already wrote the original + thumbnail to storage; since the
        # database record was never created, clean those orphaned files up.
        # Best-effort: if delete itself fails, we still report the original
        # create error to the user rather than masking it.
        HuddlPhotos.delete(metadata.storage_path)
        HuddlPhotos.delete(metadata.thumbnail_path)
        {:ok, {:error, {entry.client_name, reason}}}
    end
  end

  defp put_upload_result_flash(socket, _successes, 0), do: socket

  defp put_upload_result_flash(socket, total, total),
    do: put_flash(socket, :info, "Photos uploaded.")

  defp put_upload_result_flash(socket, successes, total) do
    saved = if successes == 0, do: "No", else: "#{successes} of #{total}"
    put_flash(socket, :error, "#{saved} photos uploaded. Check the details below.")
  end

  defp photo_upload_error_to_string(:too_large), do: "Each photo must be 5 MB or smaller."

  defp photo_upload_error_to_string(reason)
       when reason in [
              :not_accepted,
              :invalid_extension,
              :invalid_image,
              "Invalid file type. Allowed: JPG, PNG, WebP"
            ],
       do: "Choose a JPG, PNG, or WebP image."

  defp photo_upload_error_to_string({reason, _limit} = budget)
       when reason in [:side_too_long, :too_many_pixels],
       do: ImageUpload.budget_message(budget)

  defp photo_upload_error_to_string(reason)
       when reason in [:too_many_frames, :too_many_scans, :decode_timeout, :upload_busy],
       do: ImageUpload.budget_message(reason)

  defp photo_upload_error_to_string(:too_many_files), do: "Choose up to 10 photos at a time."
  defp photo_upload_error_to_string(_), do: "Could not save this photo. Please try again."

  @impl true
  def handle_event("rsvp", _, socket) do
    change_rsvp(
      socket,
      &Communities.rsvp_huddl/3,
      "You're going! See you there.",
      "We couldn't save your RSVP. Please try again."
    )
  end

  def handle_event("join_waitlist", _, socket) do
    change_rsvp(
      socket,
      &Communities.join_waitlist_huddl/3,
      "Added to the waitlist. We'll email you if a spot opens up.",
      "Couldn't join the waitlist. Please try again."
    )
  end

  def handle_event("cancel_rsvp", _, socket) do
    change_rsvp(
      socket,
      &Communities.cancel_rsvp_huddl/3,
      "RSVP cancelled.",
      "We couldn't cancel your RSVP. Please try again.",
      "You can only cancel your own RSVP."
    )
  end

  # A spot can open for someone while they decide to stop waiting for one.
  def handle_event("leave_waitlist", _, socket) do
    {:noreply, socket} =
      change_rsvp(
        socket,
        &Communities.leave_waitlist_huddl/3,
        "Removed from the waitlist.",
        "We couldn't take you off the waitlist. Please try again."
      )

    if socket.assigns.attendance == :attending,
      do: {:noreply, spot_opened(socket)},
      else: {:noreply, socket}
  end

  @impl true
  def handle_event("join_group", _, socket) do
    huddl = socket.assigns.huddl
    user = socket.assigns.current_user

    case Communities.join_group(huddl.group.id, %{source: :huddl_page}, actor: user) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(:just_joined_group?, true)
         |> put_flash(:info, "You're now a member of #{huddl.group.name}.")
         |> refresh_attendance(huddl, user)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Couldn't join the group. Please try again.")}
    end
  end

  @impl true
  def handle_event("dismiss_join_suggestion", _, socket) do
    huddl = socket.assigns.huddl
    user = socket.assigns.current_user

    case Communities.dismiss_join_suggestion(huddl.group.id, actor: user) do
      {:ok, _} ->
        {:noreply, assign(socket, :join_suggestion, :none)}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Couldn't save that. Please try again.")}
    end
  end

  @impl true
  def handle_event("validate_photos", _params, socket) do
    upload = socket.assigns.uploads.huddl_photos

    {socket, errors, _accepted} =
      Enum.reduce(upload.entries, {socket, [], 0}, fn entry, {socket, errors, accepted} ->
        reasons = upload_errors(upload, entry)

        reasons =
          if accepted >= upload.max_entries, do: [:too_many_files | reasons], else: reasons

        if reasons == [] do
          {socket, errors, accepted + 1}
        else
          messages =
            Enum.map(reasons, &(entry.client_name <> ": " <> photo_upload_error_to_string(&1)))

          {cancel_upload(socket, :huddl_photos, entry.ref), errors ++ messages, accepted}
        end
      end)

    {:noreply, assign(socket, :photo_upload_errors, errors)}
  end

  @impl true
  def handle_event("cancel_photo_upload", %{"ref" => ref}, socket) do
    {:noreply, cancel_upload(socket, :huddl_photos, ref)}
  end

  @impl true
  def handle_event("upload_photos", _params, %{assigns: %{can_change_photos: false}} = socket) do
    {:noreply, socket}
  end

  @impl true
  def handle_event("upload_photos", _params, socket) do
    huddl = socket.assigns.huddl
    user = socket.assigns.current_user

    results =
      consume_uploaded_entries(socket, :huddl_photos, fn %{path: path}, entry ->
        upload_one_photo(path, entry, huddl.id, user)
      end)

    {successes, failures} = Enum.split_with(results, &match?({:ok, _photo}, &1))

    socket = load_photos(socket, huddl, user, socket.assigns.can_view_photos)

    errors =
      Enum.map(failures, fn {:error, {name, reason}} ->
        name <> ": " <> photo_upload_error_to_string(reason)
      end)

    socket = update(socket, :photo_upload_errors, &(&1 ++ errors))
    {:noreply, put_upload_result_flash(socket, length(successes), length(results))}
  end

  @impl true
  def handle_event("confirm_delete_photo", %{"id" => id}, socket) do
    photo = socket.assigns.photo_details |> Map.values() |> Enum.find(&(&1.id == id))

    {:noreply, assign(socket, :confirming_delete_photo, photo)}
  end

  @impl true
  def handle_event("cancel_delete_photo", _params, socket) do
    {:noreply, assign(socket, :confirming_delete_photo, nil)}
  end

  @impl true
  def handle_event("delete_photo", _params, socket) do
    %{huddl: huddl, current_user: user, confirming_delete_photo: chosen} = socket.assigns
    socket = assign(socket, :confirming_delete_photo, nil)

    with %{id: id} <- chosen,
         {:ok, photo} <- Communities.get_huddl_photo_by_id(id, actor: user),
         :ok <- Communities.destroy_huddl_photo(photo, actor: user) do
      {:noreply, load_photos(socket, huddl, user, socket.assigns.can_view_photos)}
    else
      _ ->
        {:noreply, put_flash(socket, :error, "We couldn't delete that photo. Please try again.")}
    end
  end

  @impl true
  def handle_event("view_photo", %{"url" => url}, socket) do
    if url in socket.assigns.photo_urls do
      {:noreply, assign(socket, :selected_photo_url, url)}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_event("close_photo", _params, socket) do
    {:noreply, assign(socket, :selected_photo_url, nil)}
  end

  def handle_event("navigate_photo", %{"key" => "ArrowRight"}, socket),
    do: {:noreply, shift_selected_photo(socket, 1)}

  def handle_event("navigate_photo", %{"key" => "ArrowLeft"}, socket),
    do: {:noreply, shift_selected_photo(socket, -1)}

  def handle_event("navigate_photo", _params, socket), do: {:noreply, socket}

  def handle_event("next_photo", _params, socket), do: {:noreply, shift_selected_photo(socket, 1)}

  def handle_event("prev_photo", _params, socket),
    do: {:noreply, shift_selected_photo(socket, -1)}

  def handle_event("confirm_delete_huddl", _, socket),
    do: {:noreply, assign(socket, :confirming, :delete)}

  def handle_event("confirm_cancel_huddl", _, socket),
    do: {:noreply, assign(socket, :confirming, :cancel)}

  def handle_event("confirm_give_up_spot", _, socket),
    do: {:noreply, assign(socket, :confirming, :give_up_spot)}

  def handle_event("confirm_leave_waitlist", _, socket),
    do: {:noreply, assign(socket, :confirming, :leave_waitlist)}

  def handle_event(dismiss, _, socket)
      when dismiss in ["cancel_delete_huddl", "cancel_cancel_huddl", "keep_spot"],
      do: {:noreply, assign(socket, :confirming, nil)}

  def handle_event("publish_huddl", _, socket),
    do: publish(socket, false, published_message(socket.assigns.huddl))

  def handle_event("publish_series", _, socket) do
    publish(
      socket,
      true,
      "All draft dates that haven't ended are published. Members can now discover and RSVP to them."
    )
  end

  def handle_event("cancel_huddl", %{"cancel" => params}, socket) do
    huddl = socket.assigns.huddl
    user = socket.assigns.current_user

    case Communities.cancel_huddl(huddl, params["cancellation_reason"], actor: user) do
      {:ok, _cancelled} ->
        {:noreply,
         socket
         |> put_flash(:info, "Huddl cancelled. Attendees have been notified.")
         |> push_navigate(to: ~p"/groups/#{huddl.group.slug}/huddlz/#{huddl.id}")}

      {:error, _error} ->
        {:noreply,
         socket
         |> assign(:confirming, nil)
         |> put_flash(:error, "This huddl could not be cancelled.")}
    end
  end

  def handle_event("delete_huddl", _, socket) do
    huddl = socket.assigns.huddl
    user = socket.assigns.current_user

    case Communities.destroy_huddl(huddl, actor: user) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(:info, "Huddl deleted.")
         |> redirect(to: ~p"/groups/#{huddl.group.slug}")}

      {:error, _} ->
        {:noreply,
         socket
         |> assign(:confirming, nil)
         |> put_flash(:error, "We couldn't delete the huddl. Please try again.")}
    end
  end

  @impl true
  def handle_event("toggle_going", _, socket) do
    {:noreply,
     socket
     |> assign(:going_expanded, !socket.assigns.going_expanded)
     |> refresh_attendance(socket.assigns.huddl, socket.assigns.current_user)}
  end

  defp change_rsvp(socket, change, done, failed, forbidden \\ nil) do
    %{huddl: huddl, current_user: user} = socket.assigns
    socket = assign(socket, :confirming, nil)

    case change.(huddl, %{}, actor: user) do
      {:ok, _} ->
        {:noreply, socket |> put_flash(:info, done) |> refresh_attendance(huddl, user)}

      {:error, error} ->
        forbidden? = is_struct(error, Ash.Error.Forbidden)
        {:noreply, put_flash(socket, :error, (forbidden? && forbidden) || failed)}
    end
  end

  @impl true
  def handle_info({event, id}, %{assigns: %{huddl: %{id: id} = huddl}} = socket)
      when event in [:huddl_changed, :huddl_ended] do
    {:noreply, refresh_attendance(socket, huddl, socket.assigns.current_user)}
  end

  def handle_info({change, _group_id}, socket)
      when change in [:group_changed, :group_membership_changed] do
    {:noreply, refresh_attendance(socket, socket.assigns.huddl, socket.assigns.current_user)}
  end

  def handle_info({:huddl_ended, _id}, socket), do: {:noreply, socket}

  # Nothing is written when a huddl ends, so no change is broadcast. A page
  # that is open across the end time reloads itself: the RSVP controls and
  # the meeting link go, and the photos and the turnout prompt arrive.
  @end_refresh_horizon :timer.hours(24)
  @end_refresh_margin 500

  defp refresh_when_ended(socket, huddl) do
    if timer = socket.assigns[:end_refresh_timer], do: Process.cancel_timer(timer)

    until_end = DateTime.diff(huddl.ends_at, DateTime.utc_now(), :millisecond)

    timer =
      if connected?(socket) and Huddl.published?(huddl) and not Huddl.cancelled?(huddl) and
           until_end > 0 and
           until_end < @end_refresh_horizon do
        Process.send_after(self(), {:huddl_ended, huddl.id}, until_end + @end_refresh_margin)
      end

    assign(socket, :end_refresh_timer, timer)
  end

  defp refresh_attendance(socket, huddl, user) do
    case Communities.get_huddl(huddl.id, load: @huddl_loads, actor: user) do
      {:ok, %{group: %{slug: slug}}} when slug != huddl.group.slug ->
        socket
        |> HuddlzWeb.LiveUserAuth.refresh_sidebar_groups()
        |> push_patch(to: ~p"/groups/#{slug}/huddlz/#{huddl.id}", replace: true)

      {:ok, %{group: %{slug: _slug}} = reloaded} ->
        assign_huddl(socket, reloaded)

      {:ok, _hidden_group} ->
        unavailable_huddl(socket, user)

      # Lost access: visit the page again so the fresh mount decides, as
      # every page does when access changes. A transient failure keeps the
      # page as it is.
      {:error, error} ->
        if unavailable?(error), do: HuddlzWeb.LiveUserAuth.revisit(socket), else: socket
    end
  end

  defp unavailable_huddl(socket, user) do
    socket
    |> put_flash(:error, "This huddl is no longer available.")
    |> push_navigate(to: if(user, do: ~p"/agenda", else: ~p"/discover"))
  end

  defp assign_huddl(socket, huddl) do
    user = socket.assigns.current_user
    {attendance, waitlist_position} = attendance_info(huddl, user)
    meta = huddl_meta(huddl)

    socket
    |> assign(:page_title, huddl.title)
    |> assign(:meta, meta)
    |> assign(:canonical_url, if(huddl.is_publicly_visible, do: meta.url))
    |> assign(:huddl, huddl)
    |> assign(:attendance, attendance)
    |> assign(:waitlist_position, waitlist_position)
    |> drop_answered_question()
    |> assign(:going_visible, @going_visible)
    |> refresh_when_ended(huddl)
    |> assign_going(huddl, user, attendance)
    |> assign_group_membership(huddl.group, user)
    |> assign_join_suggestion(huddl, attendance)
    |> assign_organizer_actions(huddl, user)
    |> assign_turnout(huddl, user)
    |> assign_gallery(huddl, user)
    |> assign_updates(huddl)
    |> assign_chat(huddl)
  end

  # A question about someone's spot goes away once their spot has changed or the
  # huddl is off, so they never answer a different one than they read.
  defp drop_answered_question(
         %{assigns: %{confirming: confirming, huddl: %{status: status}}} = socket
       )
       when confirming in [:give_up_spot, :leave_waitlist] and status in [:completed, :cancelled],
       do: assign(socket, :confirming, nil)

  defp drop_answered_question(%{assigns: %{confirming: :leave_waitlist} = assigns} = socket)
       when assigns.attendance != :waitlisted do
    socket = assign(socket, :confirming, nil)
    if assigns.attendance == :attending, do: spot_opened(socket), else: socket
  end

  defp drop_answered_question(%{assigns: %{confirming: :give_up_spot} = assigns} = socket)
       when assigns.attendance != :attending or not assigns.huddl.at_capacity,
       do: assign(socket, :confirming, nil)

  defp drop_answered_question(socket), do: socket

  defp publish(socket, whole_series?, message) do
    %{huddl: huddl, current_user: user} = socket.assigns

    case Communities.publish_huddl(huddl, %{whole_series: whole_series?}, actor: user) do
      {:ok, _published} ->
        {:noreply,
         socket
         |> put_flash(:info, message)
         |> push_navigate(to: ~p"/groups/#{huddl.group.slug}/huddlz/#{huddl.id}")}

      {:error, %{errors: [%{field: :whole_series, message: message} | _]}} ->
        {:noreply, put_flash(socket, :error, message)}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, "This huddl could not be published.")}
    end
  end

  defp published_message(%{in_series: true}),
    do: "This date is published. Any other draft dates in the series still need publishing."

  defp published_message(_huddl),
    do: "Huddl published. Members can now discover and RSVP to it."

  defp spot_opened(socket) do
    put_flash(
      socket,
      :info,
      "A spot just opened up, so you're going. If you can't make it, cancel your RSVP."
    )
  end

  # The Hosted by card knows whether the viewer belongs to the group: a member
  # sees so, anyone who may join a public group can do it from here, and
  # everyone else (signed out, unconfirmed, archived group) gets the plain link.
  defp assign_group_membership(socket, _group, nil), do: assign(socket, :group_membership, :none)

  defp assign_group_membership(socket, group, user) do
    membership =
      case Communities.get_membership_in_group(group.id, actor: user) do
        {:ok, %GroupMember{role: role}} -> role
        _ -> if joinable?(group, user), do: :joinable, else: :none
      end

    assign(socket, :group_membership, membership)
  end

  # A drop-in holds an RSVP or a waitlist spot without belonging to the
  # group. The RSVP state tells them once that they can join; right after
  # they do, the same spot confirms it.
  defp assign_join_suggestion(socket, huddl, attendance) do
    going? = attendance in [:attending, :waitlisted] and dock_rsvp?(huddl) == true

    suggestion =
      case {going?, socket.assigns.group_membership, socket.assigns.just_joined_group?} do
        {true, :joinable, _} -> open_suggestion(huddl.group, socket.assigns.current_user)
        {true, :member, true} -> :joined
        _ -> :none
      end

    assign(socket, :join_suggestion, suggestion)
  end

  # "Not now", leaving the group and being removed from it each end the
  # reminder for that group for good.
  defp open_suggestion(group, user) do
    case Communities.get_drop_in_reminder(group.id, actor: user, not_found_error?: false) do
      {:ok, %{suppressed?: true}} -> :none
      _ -> :suggest
    end
  end

  defp suggestion_lead(:waitlisted), do: "You're on the waitlist."
  defp suggestion_lead(_attendance), do: "You're going."

  defp joinable?(group, user) do
    Group.active?(group) &&
      Ash.can?({GroupMember, :join_group, %{group_id: group.id}}, user)
  end

  defp assign_organizer_actions(socket, huddl, user) do
    open? = Group.active?(huddl.group)

    assign(socket,
      can_edit_huddl: Huddl.editable_by?(huddl, user),
      can_copy_huddl: open? && Communities.can_create_huddl?(user, %{group_id: huddl.group_id}),
      can_publish_huddl:
        open? && Huddl.publishable?(huddl) && Communities.can_publish_huddl?(user, huddl),
      can_cancel_huddl:
        open? && Huddl.cancellable?(huddl) && Communities.can_cancel_huddl?(user, huddl),
      can_delete_huddl: open? && Communities.can_destroy_huddl?(user, huddl)
    )
  end

  # Turnout is shown once a huddl has ended, to organizers only. It is
  # recorded from Organize, where past huddlz are reviewed (#540); this
  # page only reads it back.
  defp assign_turnout(socket, huddl, user) do
    can_see =
      huddl.status == :completed && not is_nil(user) && Group.active?(huddl.group) &&
        Communities.can_record_turnout?(user, huddl)

    assign(socket, :can_see_turnout, can_see)
  end

  # Turnout fields are organizer-only; other viewers receive a forbidden marker.
  defp turnout(huddl, field) do
    case Map.get(huddl, field) do
      %Ash.ForbiddenField{} -> nil
      value -> value
    end
  end

  defp huddl_meta(huddl) do
    %{
      title: "#{huddl.title} · #{preview_when(huddl)}",
      description: MetaHelpers.description(huddl, "Find and join this huddl on huddlz."),
      type: "event",
      url: url(~p"/groups/#{huddl.group.slug}/huddlz/#{huddl.id}"),
      image:
        MetaHelpers.image_url(huddl.display_image_url, HuddlCoverImages) ||
          url(~p"/og/huddlz/#{huddl.id}/card.png")
    }
  end

  # "Sat, Jul 20, 2030 · 12:00 PM EDT": a pasted link is read later and
  # elsewhere, so the year and zone stay in, unlike the page's own hero line.
  defp preview_when(huddl) do
    starts_at = DateTime.shift_zone!(huddl.starts_at, huddl.time_zone)

    "#{Calendar.strftime(starts_at, "%a, %b %-d, %Y")} · #{format_time_only(starts_at)} #{starts_at.zone_abbr}"
  end

  defp previous_start(huddl),
    do: DateTime.shift_zone!(huddl.previous_starts_at, huddl.previous_time_zone)

  # You see who's going only if you're going, so nobody else pays for the query.
  defp assign_going(socket, huddl, user, attendance)
       when attendance in [:attending, :waitlisted] do
    socket = assign_new(socket, :going_expanded, fn -> false end)

    going =
      huddl.id
      |> Communities.list_huddl_attendees!(
        actor: user,
        load: [:display_name, :picture_url, :account_suspended]
      )
      |> Enum.sort_by(&(&1.user_id != user.id))

    socket
    |> assign(:can_view_going, true)
    |> assign(:going_count, length(going))
    |> stream(:going, visible_going(going, socket.assigns.going_expanded), reset: true)
  end

  defp assign_going(socket, _huddl, _user, _attendance) do
    socket
    |> assign(:can_view_going, false)
    |> assign(:going_count, 0)
    |> assign(:going_expanded, false)
    |> stream(:going, [], reset: true)
  end

  defp visible_going(going, true), do: going
  defp visible_going(going, false), do: Enum.take(going, @going_visible)

  defp going_heading(%{status: :completed}), do: "RSVPd"
  defp going_heading(_huddl), do: "Going"

  defp going_locked_copy(%{status: :completed}, _user),
    do: "Only people who RSVPd can see this list."

  defp going_locked_copy(_huddl, nil), do: "Sign in and RSVP to see who's going."

  defp going_locked_copy(%{at_capacity: true}, _user), do: "Join the waitlist to see who's going."
  defp going_locked_copy(_huddl, _user), do: "RSVP to see who's going."

  defp attendance_info(_huddl, nil), do: {:none, nil}

  defp attendance_info(huddl, user) do
    case Communities.check_user_rsvp(huddl.id, actor: user, load: [:waitlist_position]) do
      {:ok, [%{waitlisted_at: nil} | _]} ->
        {:attending, nil}

      {:ok, [%{waitlisted_at: %DateTime{}, waitlist_position: position} | _]} ->
        {:waitlisted, position}

      _ ->
        {:none, nil}
    end
  end

  defp group_meta(group) do
    [
      member_count_label(group.member_count),
      group.location,
      if(!group.is_public, do: "Private group")
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" · ")
  end

  defp hero_eyebrow(huddl) do
    [
      event_type_label(huddl.event_type),
      HuddlStatus.label(huddl.status),
      huddl.is_private && "Members only"
    ]
    |> Enum.filter(& &1)
    |> Enum.join(" · ")
  end

  defp assign_gallery(socket, huddl, user) do
    can_change_photos =
      huddl.gallery_visible && Group.active?(huddl.group) &&
        Communities.can_create_huddl_photo?(user, %{huddl_id: huddl.id})

    socket
    |> assign(:can_view_photos, huddl.gallery_visible)
    |> assign(:can_change_photos, can_change_photos)
    |> load_photos(huddl, user, huddl.gallery_visible)
  end

  defp load_photos(socket, huddl, user, true) do
    {:ok, photos} = Communities.list_huddl_photos(huddl.id, actor: user)

    urls = Enum.map(photos, &HuddlPhotos.url(&1.storage_path))

    socket
    |> assign(
      :selected_photo_url,
      if(socket.assigns.selected_photo_url in urls, do: socket.assigns.selected_photo_url)
    )
    |> assign(
      :photo_details,
      Map.new(photos, fn photo ->
        {HuddlPhotos.url(photo.storage_path),
         %{
           id: photo.id,
           filename: photo.filename,
           thumbnail_url: HuddlPhotos.url(photo.thumbnail_path),
           uploader_name: photo.uploader.display_name || "Member"
         }}
      end)
    )
    |> assign(:photo_count, length(photos))
    |> restream_photos(photos, urls)
  end

  defp load_photos(socket, _huddl, _user, false) do
    socket
    |> assign(:photo_details, %{})
    |> assign(:selected_photo_url, nil)
    |> assign(:confirming_delete_photo, nil)
    |> assign(:photo_count, 0)
    |> restream_photos([], [])
  end

  # Every photo upload broadcasts `huddl_changed`, which lands here as a full
  # refresh. Resetting the stream on each one tears the tiles down and rebuilds
  # them, which drops keyboard focus mid-interaction, so only reset when the set
  # of photos actually changed. The first load always streams: `photo_urls` is
  # unset until then.
  defp restream_photos(socket, photos, urls) do
    changed? = Map.get(socket.assigns, :photo_urls) != urls

    socket = assign(socket, :photo_urls, urls)

    if changed?, do: stream(socket, :huddl_photos, photos, reset: true), else: socket
  end

  defp photo_position(urls, url), do: (Enum.find_index(urls, &(&1 == url)) || 0) + 1

  defp shift_selected_photo(socket, offset) do
    urls = socket.assigns.photo_urls
    count = length(urls)

    case Enum.find_index(urls, &(&1 == socket.assigns.selected_photo_url)) do
      nil ->
        socket

      index ->
        next_url = Enum.at(urls, rem(index + offset + count, count))
        assign(socket, :selected_photo_url, next_url)
    end
  end

  defp event_type_label(:in_person), do: "In-person huddl"
  defp event_type_label(:virtual), do: "Online huddl"
  defp event_type_label(:hybrid), do: "Hybrid huddl"
  defp event_type_label(_), do: "Huddl"

  # The group is named by the linked mark above the title, so the meta row
  # only carries the schedule and place.
  defp hero_meta_segments(huddl) do
    Enum.reject([hero_when_segment(huddl), hero_location_segment(huddl)], &is_nil/1)
  end

  defp hero_when_segment(%{status: :in_progress} = huddl) do
    if huddl.ends_at do
      "Started #{format_time_only(huddl.starts_at, huddl.time_zone)} · ends #{format_time_only(huddl.ends_at, huddl.time_zone)}"
    else
      "Started #{format_time_only(huddl.starts_at, huddl.time_zone)}"
    end
  end

  defp hero_when_segment(%{status: :cancelled} = huddl) do
    "Was scheduled for #{format_short_date(huddl.starts_at, huddl.time_zone)}"
  end

  defp hero_when_segment(%{status: :completed} = huddl) do
    "#{format_short_date(huddl.starts_at, huddl.time_zone)} · #{huddl.rsvp_count} RSVPd"
  end

  defp hero_when_segment(huddl) do
    "#{format_short_date(huddl.starts_at, huddl.time_zone)} · #{format_time_only(huddl.starts_at, huddl.time_zone)}"
  end

  defp hero_location_segment(%{event_type: :hybrid, physical_location: loc}) when is_binary(loc),
    do: "#{loc} & online"

  defp hero_location_segment(%{event_type: :in_person, physical_location: loc})
       when is_binary(loc),
       do: loc

  defp hero_location_segment(%{event_type: :virtual}), do: "Online"
  defp hero_location_segment(_), do: nil

  defp first_line(text), do: text |> String.split("\n", parts: 2) |> hd()

  defp capacity_fact_label(%{status: :completed}), do: "RSVPs"
  defp capacity_fact_label(_), do: "Capacity"

  defp format_fact_capacity(%{status: :completed, rsvp_count: 0}), do: "No one RSVPd"

  defp format_fact_capacity(%{status: :completed, rsvp_count: count}),
    do: ngettext("1 person RSVPd", "%{count} people RSVPd", count)

  defp format_fact_capacity(%{status: :draft, max_attendees: nil}), do: "No limit"

  defp format_fact_capacity(%{status: :draft, max_attendees: max}),
    do: ngettext("1 spot", "%{count} spots", max)

  defp format_fact_capacity(%{rsvp_count: 0, max_attendees: nil}), do: "Be the first to RSVP!"

  defp format_fact_capacity(%{rsvp_count: count, max_attendees: nil}),
    do: ngettext("1 person attending", "%{count} people attending", count)

  defp format_fact_capacity(%{max_attendees: max} = huddl) when is_integer(max) and max > 0 do
    base = "#{huddl.rsvp_count}/#{max} spots filled · #{capacity_status(huddl)}"

    case huddl.waitlist_count do
      n when is_integer(n) and n > 0 -> "#{base} · #{n} waitlisted"
      _ -> base
    end
  end

  defp capacity_bar_class(huddl) do
    if capacity_percent(huddl) >= 80, do: "warn"
  end

  defp capacity_percent(%{max_attendees: nil}), do: 0

  defp capacity_percent(huddl) do
    min(round(huddl.rsvp_count / huddl.max_attendees * 100), 100)
  end

  defp capacity_status(huddl) do
    cond do
      huddl.at_capacity -> "Huddl full"
      capacity_percent(huddl) >= 80 -> "Almost full"
      capacity_percent(huddl) >= 50 -> "Filling up"
      true -> "Plenty of space"
    end
  end

  defp description_paragraphs(text) do
    text
    |> String.split(~r/\r?\n\r?\n/, trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp format_short_date(datetime, time_zone) do
    datetime
    |> DateTime.shift_zone!(time_zone)
    |> format_short_date()
  end

  defp format_short_date(datetime) do
    Calendar.strftime(datetime, "%a, %b %-d")
  end

  defp format_time_only(datetime, time_zone) do
    datetime
    |> DateTime.shift_zone!(time_zone)
    |> format_time_only()
  end

  defp format_time_only(datetime) do
    Calendar.strftime(datetime, "%-I:%M %p")
  end
end
