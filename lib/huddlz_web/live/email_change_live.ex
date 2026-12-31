defmodule HuddlzWeb.EmailChangeLive do
  use HuddlzWeb, :live_view
  alias Huddlz.Accounts.EmailChange
  alias Huddlz.Accounts.User.Errors.InboxBarred
  on_mount {HuddlzWeb.LiveUserAuth, :app}

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    pending =
      case EmailChange.review(token) do
        {:ok, pending} -> pending
        _ -> nil
      end

    {:ok,
     assign(socket,
       token: token,
       pending: pending,
       result: nil,
       page_title: "Approve email change"
     )}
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
    >
      <div class="auth-state">
        <h1>Approve email change</h1>
        <%= cond do %>
          <% @result -> %>
            <p role="status">{@result}</p>
            <div class="auth-state-actions">
              <.link navigate={~p"/profile"} class="btn-primary">Go to profile settings</.link>
              <.link navigate={~p"/reset"} class="btn-secondary">Reset your password</.link>
            </div>
          <% @impersonation -> %>
            <p>Only the account holder can change sign-in settings.</p>
          <% @pending -> %>
            <p>
              Change from <strong>{@pending["old_email"]}</strong>
              to <strong>{@pending["new_email"]}</strong>.
            </p>
            <p>Both inboxes must approve before your sign-in and recovery address changes.</p>
            <div class="auth-state-actions">
              <.button variant={:primary} phx-click="approve" phx-disable-with="Approving…">Approve email change</.button>
              <.button phx-click="report" phx-disable-with="Cancelling…">Report and cancel this request</.button>
            </div>
          <% true -> %>
            <p>This approval link is invalid, expired, or already used.</p>
            <.link navigate={~p"/profile"} class="btn-secondary">Go to profile settings</.link>
        <% end %>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def handle_event("report", _params, socket) do
    result =
      case EmailChange.report(socket.assigns.token, socket.assigns.current_user) do
        {:ok, _} ->
          "Request reported and cancelled. No email address was changed. If you own this huddlz account, reset your password to secure it."

        {:error, _} ->
          "This request is no longer pending."
      end

    {:noreply, assign(socket, result: result)}
  end

  @impl true
  def handle_event("approve", _params, socket) do
    result =
      case EmailChange.approve(socket.assigns.token, socket.assigns.current_user) do
        {:ok, %{pending_email_change: nil}} ->
          "Your email address has been changed"

        {:ok, _} ->
          "Approval recorded. The other inbox still needs to approve."

        {:error, %{errors: [%InboxBarred{} = barred]}} ->
          Exception.message(barred)

        {:error, _} ->
          "This approval could not be completed. The link may be expired or used, or the address may already be in use."
      end

    {:noreply, assign(socket, result: result)}
  end
end
