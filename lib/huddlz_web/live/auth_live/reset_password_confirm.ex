defmodule HuddlzWeb.AuthLive.ResetPasswordConfirm do
  @moduledoc """
  Reset-confirm page at `/reset/:token`. Renders either the new-password form
  (when the token is valid) or an expired-link state (when it isn't).
  """
  use HuddlzWeb, :live_view

  alias AshPhoenix.Form
  alias Huddlz.Accounts.PasswordReset
  alias Huddlz.Accounts.User
  alias HuddlzWeb.AuthReturnSession
  alias HuddlzWeb.AuthReturnTo
  alias HuddlzWeb.FormFocus

  @impl true
  def mount(%{"token" => token}, session, socket) do
    strategy = AshAuthentication.Info.strategy!(User, :password)
    reset_action = strategy.resettable.password_reset_action_name
    token_action = Atom.to_string(reset_action)
    domain = AshAuthentication.Info.authentication_domain!(User)

    socket =
      socket
      |> assign(:page_title, "Set new password")
      |> assign(:body_class, "is-auth")
      |> assign(:return_to, AuthReturnSession.destination(session))

    with {:ok, %{"act" => ^token_action, "sub" => subject} = claims, _resource} <-
           AshAuthentication.Jwt.verify(token, User),
         {:ok, user} <- AshAuthentication.subject_to_user(subject, User),
         true <- PasswordReset.for_current_address?(claims, user) do
      form =
        Form.for_update(user, reset_action,
          params: %{"reset_token" => token},
          domain: domain,
          as: "user",
          id: "user-password-reset-password-with-token",
          context: %{strategy: strategy, private: %{ash_authentication?: true}},
          post_process_errors: &HuddlzWeb.AuthFormErrors.post_process/3
        )

      {:ok,
       socket
       |> assign(:form, to_form(form))
       |> assign(:token, token)
       |> assign(:token_valid, true)
       |> assign(:trigger_action, false)}
    else
      _ ->
        {:ok, assign(socket, token_valid: false, trigger_action: false)}
    end
  end

  def mount(_params, session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Set new password")
     |> assign(:body_class, "is-auth")
     |> assign(:return_to, AuthReturnSession.destination(session))
     |> assign(:token_valid, false)
     |> assign(:trigger_action, false)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.auth_shell flash={@flash}>
      <%= if @token_valid do %>
        <h1>Set a new password</h1>
        <p class="lede">Almost there. Pick a new password and you'll be signed in.</p>

        <.form
          for={@form}
          phx-change="validate"
          phx-submit="reset_password"
          phx-trigger-action={@trigger_action}
          action="/auth/user/password/reset"
          method="POST"
          id="reset-password-confirm-form"
          class="auth-card"
        >
          <input
            type="hidden"
            name={Phoenix.HTML.Form.input_name(@form, :reset_token)}
            value={@token}
          />

          <%= if @form[:reset_token].errors != [] do %>
            <.expired_token_state return_to={@return_to} />
          <% else %>
            <div class="form-grid">
              <.input
                field={@form[:password]}
                type="password"
                label="New password"
                autocomplete="new-password"
                help="At least 8 characters."
              />
              <.input
                field={@form[:password_confirmation]}
                type="password"
                label="Confirm new password"
                autocomplete="new-password"
              />
            </div>
            <div class="form-foot">
              <button type="submit" class="btn-primary" phx-disable-with="Resetting...">
                Reset password
              </button>
            </div>
          <% end %>
        </.form>
      <% else %>
        <.expired_token_state return_to={@return_to} />
      <% end %>
    </Layouts.auth_shell>
    """
  end

  defp expired_token_state(assigns) do
    ~H"""
    <div class="auth-state warn">
      <div class="icon-mark">
        <Layouts.auth_state_icon name="warn" />
      </div>
      <h2>This password reset link is invalid or has expired</h2>
      <p>The link may have expired or already been used. Request a fresh one.</p>
      <.link navigate={AuthReturnTo.path(~p"/reset", @return_to)} class="btn-primary">Request new reset link</.link>
    </div>
    """
  end

  @impl true
  def handle_event("validate", %{"user" => params}, socket) do
    form = socket.assigns.form.source |> Form.validate(params, errors: false)
    {:noreply, assign(socket, form: to_form(form))}
  end

  def handle_event("reset_password", %{"user" => params}, socket) do
    params = Map.put_new(params, "reset_token", socket.assigns.token)
    form = socket.assigns.form.source |> Form.validate(params)

    socket =
      socket
      |> assign(:form, to_form(form))
      |> assign(:trigger_action, form.valid?)
      |> FormFocus.first_error("reset-password-confirm-form")

    {:noreply, socket}
  end
end
