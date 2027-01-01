defmodule HuddlzWeb.GroupInvitationLive do
  @moduledoc """
  Lets an invited person review and respond to a private-group invitation.
  """

  use HuddlzWeb, :live_view

  import HuddlzWeb.GroupUpdates, only: [follow: 2]
  import HuddlzWeb.Moments, only: [wake_at: 2]

  alias Huddlz.Accounts.ConfirmationDestination
  alias Huddlz.Communities
  alias Huddlz.Communities.GroupInvitation
  alias HuddlzWeb.GroupRole
  alias HuddlzWeb.Layouts
  alias HuddlzWeb.LiveUserAuth

  on_mount {HuddlzWeb.LiveUserAuth, :app}
  on_mount {HuddlzWeb.LiveUserAuth, {:participation, ~w(accept decline)}}

  @impl true
  def mount(params, _session, %{assigns: %{current_user: nil}} = socket) do
    return_to = invitation_path(params)
    {:ok, redirect(socket, to: ~p"/sign-in?#{[return_to: return_to]}")}
  end

  def mount(params, _session, socket) do
    user = socket.assigns.current_user

    case open_invitation(params, user) do
      {:ok, %{status: :superseded} = invitation} ->
        {:ok, show_combined_invitation(socket, invitation)}

      {:ok, invitation} ->
        ConfirmationDestination.remember(user, invitation_path(params))
        invitation = normalize_expiration(invitation, user)

        {:ok,
         socket
         |> assign(:page_title, "Group invitation")
         |> assign(:role_upgrade?, role_upgrade?(invitation, user))
         |> assign(:invitation, invitation)
         |> follow(invitations: invitation.group_id, details: invitation.group_id)
         |> wake_at([invitation.expires_at])}

      _ ->
        {:ok,
         socket
         |> put_flash(:error, unavailable_invitation_message(params))
         |> push_navigate(to: ~p"/notifications?filter=invites")}
    end
  end

  # An invitation that waits for an answer is opened again when it expires, or
  # when it or its group changes elsewhere. One that is settled stays as it is.
  @impl true
  def handle_info({:invitation_changed, id}, %{assigns: %{invitation: %{id: id}}} = socket),
    do: {:noreply, reopen(socket)}

  def handle_info({:invitation_changed, _another_id}, socket), do: {:noreply, socket}
  def handle_info({:group_changed, _group_id}, socket), do: {:noreply, reopen(socket)}
  def handle_info(:moment_passed, socket), do: {:noreply, reopen(socket)}

  defp reopen(%{assigns: %{invitation: %{status: :pending}}} = socket),
    do: LiveUserAuth.revisit(socket)

  defp reopen(socket), do: socket

  @impl true
  def handle_event("accept", _params, socket) do
    invitation = socket.assigns.invitation

    case invitation.status do
      :pending ->
        accept_invitation(socket, invitation)

      :accepted ->
        {:noreply, put_flash(socket, :info, "You already accepted this invitation.")}

      status ->
        {:noreply, put_flash(socket, :error, unavailable_message(status))}
    end
  end

  def handle_event("decline", _params, socket) do
    invitation = socket.assigns.invitation

    case invitation.status do
      :pending ->
        decline_invitation(socket, invitation)

      :declined ->
        {:noreply, put_flash(socket, :info, "You already declined this invitation.")}

      status ->
        {:noreply, put_flash(socket, :error, unavailable_message(status))}
    end
  end

  defp accept_invitation(socket, invitation) do
    user = socket.assigns.current_user

    case Communities.accept_group_invitation(invitation, actor: user) do
      {:ok, accepted} ->
        message =
          if socket.assigns.role_upgrade?,
            do: "You’re now an organizer of #{invitation.group.name}.",
            else: "Welcome to #{invitation.group.name}."

        {:noreply,
         socket
         |> assign(:invitation, Communities.load_group_invitation_details!(accepted))
         |> put_flash(:info, message)}

      {:error, _reason} ->
        handle_stale_response(socket, invitation, user)
    end
  end

  defp decline_invitation(socket, invitation) do
    user = socket.assigns.current_user

    case Communities.decline_group_invitation(invitation, actor: user) do
      {:ok, declined} ->
        {:noreply,
         socket
         |> assign(:invitation, Communities.load_group_invitation_details!(declined))
         |> put_flash(:info, "Invitation declined.")}

      {:error, _reason} ->
        handle_stale_response(socket, invitation, user)
    end
  end

  defp handle_stale_response(socket, invitation, user) do
    case load_invitation(invitation.id, user) do
      {:ok, %{status: :superseded} = combined} ->
        {:noreply, show_combined_invitation(socket, combined)}

      {:ok, reloaded} ->
        reloaded = normalize_expiration(reloaded, user)

        message =
          cond do
            reloaded.group.archived_at ->
              "This group is archived. Restore it before accepting invitations."

            reloaded.status == :pending ->
              "Something went wrong. Please try again."

            true ->
              unavailable_message(reloaded.status)
          end

        {:noreply,
         socket
         |> assign(:invitation, reloaded)
         |> put_flash(:error, message)}

      {:error, error} ->
        if unavailable?(error) do
          {:noreply,
           socket
           |> put_flash(:error, "That invitation isn't available.")
           |> push_navigate(to: ~p"/notifications?filter=invites")}
        else
          {:noreply,
           put_flash(socket, :error, "Couldn't refresh this invitation. Please try again.")}
        end
    end
  end

  defp show_combined_invitation(socket, invitation) do
    socket
    |> put_flash(
      :info,
      "This invitation was combined with your other invitation to #{invitation.group.name}."
    )
    |> push_navigate(to: ~p"/notifications?filter=invites")
  end

  defp unavailable_invitation_message(%{"token" => _token}) do
    "That invitation isn't available. Sign in with the email address that received it, or ask the organizer for a new invitation."
  end

  defp unavailable_invitation_message(_params), do: "That invitation isn't available."

  defp role_upgrade?(%{role: :organizer, status: status, group_id: group_id}, user)
       when status in [:pending, :declined] do
    match?({:ok, %{role: :member}}, Communities.get_membership_in_group(group_id, actor: user))
  end

  defp role_upgrade?(_invitation, _user), do: false

  defp invitation_path(%{"token" => token}), do: ~p"/invitations/email/#{token}"
  defp invitation_path(%{"id" => id}), do: ~p"/invitations/#{id}"

  defp open_invitation(%{"token" => token}, user) do
    with {:ok, %GroupInvitation{} = invitation} <-
           Communities.open_email_group_invitation(token, actor: user) do
      {:ok, Communities.load_group_invitation_details!(invitation)}
    end
  end

  defp open_invitation(%{"id" => id}, user), do: load_invitation(id, user)

  defp load_invitation(id, user) do
    with {:ok, %GroupInvitation{} = invitation} <-
           Communities.get_group_invitation_for_actor(id, actor: user, not_found_error?: true) do
      Communities.load_group_invitation_details(invitation)
    end
  end

  defp normalize_expiration(%{status: :pending, expires_at: expires_at} = invitation, user) do
    cond do
      DateTime.compare(expires_at, DateTime.utc_now()) == :gt ->
        invitation

      is_nil(invitation.invitee_id) ->
        # An opened email link can show expiry without granting an account
        # permission to change the invitation.
        %{invitation | status: :expired}

      true ->
        invitation
        |> Communities.expire_group_invitation!(actor: user)
        |> Communities.load_group_invitation_details!()
    end
  end

  defp normalize_expiration(invitation, _user), do: invitation

  defp unavailable_message(:revoked), do: "This invitation was revoked."
  defp unavailable_message(:expired), do: "This invitation expired."
  defp unavailable_message(:accepted), do: "This invitation was already accepted."
  defp unavailable_message(:declined), do: "This invitation was already declined."
  defp unavailable_message(_), do: "This invitation is no longer available."

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      sidebar_owned_groups={@sidebar_owned_groups}
      unread_notification_count={@unread_notification_count}
      active="notifications"
    >
      <.link
        id="back-to-invitations"
        class="invitation-back-link"
        navigate={~p"/notifications?filter=invites"}
      >
        <.icon name="hero-arrow-left" class="size-4" /> Back to invitations
      </.link>

      <.page_head title="Group invitation">
        {if @role_upgrade?,
          do: "Review the organizer offer for your group.",
          else: "Review who invited you and choose whether to join."}
      </.page_head>

      <div id="group-invitation" class="panel max-w-2xl">
        <div class="panel-head invitation-detail-head">
          <div class="min-w-0">
            <h2>{@invitation.group.name}</h2>
            <div class="panel-sub">
              Invited by {@invitation.inviter.display_name} · {role_label(@invitation.role)}
            </div>
          </div>
          <span
            id="invitation-status"
            class={["pill", invitation_status_class(@invitation.status)]}
          >
            {GroupRole.invitation_label(@invitation.status)}
          </span>
        </div>

        <p :if={@invitation.group.archived_at} id="invitation-group-archived" role="status">
          This group is archived. Invitations cannot be accepted until it is restored.
        </p>
        <p id="invitation-status-description" class="muted">
          {invitation_status_description(@invitation.status, @role_upgrade?)}
        </p>

        <Layouts.confirmation_required
          :if={is_nil(@current_user.confirmed_at)}
          action="accept an invitation"
        />
        <div
          :if={
            @invitation.status == :pending && is_nil(@invitation.group.archived_at) &&
              not is_nil(@current_user.confirmed_at)
          }
          class="mt-6 flex flex-wrap gap-3"
        >
          <button id="accept-invitation" type="button" class="btn-primary" phx-click="accept">
            Accept invitation
          </button>
          <button id="decline-invitation" type="button" class="btn-secondary" phx-click="decline">
            Decline
          </button>
        </div>

        <div :if={@invitation.status == :accepted} class="panel-cta">
          <.link
            id="open-invited-group"
            class="btn-primary"
            navigate={~p"/groups/#{@invitation.group.slug}"}
          >
            Open group
          </.link>
        </div>
      </div>
    </Layouts.app>
    """
  end

  defp role_label(:organizer), do: "Organizer invitation"
  defp role_label(_), do: "Member invitation"

  defp invitation_status_description(:pending, true),
    do: "You’re already a member. Accept this invitation to become an organizer."

  defp invitation_status_description(:declined, true),
    do: "You declined the organizer role. Your membership is unchanged."

  defp invitation_status_description(:pending, _) do
    "This private group stays hidden until you accept. Accepting adds it to Groups and gives you access to its roster and huddlz."
  end

  defp invitation_status_description(:already_member, _),
    do: "You already belonged to this group when this invitation reached you."

  defp invitation_status_description(:accepted, _) do
    "You accepted this invitation. This private group is now available in Groups."
  end

  defp invitation_status_description(:declined, _) do
    "You declined this invitation. The private group remains hidden from you."
  end

  defp invitation_status_description(:revoked, _) do
    "The organizer revoked this invitation, so it can no longer be accepted."
  end

  defp invitation_status_description(:expired, _) do
    "This invitation expired before it was accepted."
  end

  defp invitation_status_description(:superseded, _) do
    "This invitation was combined with your other invitation to this group. Answer that one from Invites."
  end

  defp invitation_status_class(:accepted), do: "sun"

  defp invitation_status_class(status)
       when status in [:revoked, :expired, :already_member, :superseded],
       do: "muted"

  defp invitation_status_class(_), do: "warn"
end
