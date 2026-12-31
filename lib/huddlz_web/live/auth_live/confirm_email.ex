defmodule HuddlzWeb.AuthLive.ConfirmEmail do
  @moduledoc """
  The page a new account's confirmation email links to, at
  `/confirm_new_user/:token`. A huddlz page like the other auth pages:
  one button that posts the token to the confirmation strategy, or a
  clear word when the link has expired or was already used.

  Registration signs the person in before they confirm, so the page
  accepts a signed-in visitor as well as a signed-out one.
  """
  use HuddlzWeb, :live_view

  alias AshAuthentication.Jwt
  alias Huddlz.Accounts.Confirmation

  on_mount {HuddlzWeb.LiveUserAuth, :app}

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Confirm your email")
     |> assign(:body_class, "is-auth")
     |> assign(:token, token)
     |> assign(:state, confirmation_state(token, socket.assigns))}
  end

  defp confirmation_state(token, %{impersonation: %{user: person}}) do
    subject = AshAuthentication.user_to_subject(person)

    case Jwt.peek(token) do
      {:ok, %{"sub" => ^subject}} -> :viewing
      _ -> Confirmation.link_state(token)
    end
  end

  defp confirmation_state(token, _assigns), do: Confirmation.link_state(token)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.auth_shell flash={@flash} current_user={@current_user}>
      <%= if @state == :usable do %>
        <h1>Confirm your email</h1>
        <p class="lede">
          One quick step and your account is ready: confirm that this address is yours.
        </p>

        <form
          action={~p"/auth/user/confirm_new_user"}
          method="post"
          id="confirm-email-form"
          class="auth-card"
        >
          <input type="hidden" name="_csrf_token" value={Plug.CSRFProtection.get_csrf_token()} />
          <input type="hidden" name="user[confirm]" value={@token} />
          <div class="form-foot">
            <button type="submit" class="btn-primary">Confirm my email</button>
          </div>
        </form>
      <% else %>
        <div class="auth-state warn">
          <div class="icon-mark">
            <Layouts.auth_state_icon name="warn" />
          </div>
          <%= cond do %>
            <% @state == :viewing -> %>
              <h2>Only the account holder can confirm their email.</h2>
            <% @state == :previous_address -> %>
              <h2>This link was for a previous address</h2>
              <p>
                The account has moved on to another email address since this link was sent.
                Confirm from the email sent to the current address instead.
              </p>
            <% true -> %>
              <h2>This confirmation link no longer works</h2>
              <p>
                It may have expired or already been used. Sign in, and you can get a new one if
                you still need it.
              </p>
          <% end %>
          <.link navigate={~p"/sign-in"} class="btn-primary">Sign in</.link>
        </div>
      <% end %>
    </Layouts.auth_shell>
    """
  end
end
