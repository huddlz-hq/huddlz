defmodule HuddlzWeb.AuthLive.SignIn do
  @moduledoc """
  Sign-in page at `/sign-in`. Email + password only. Mounted under the v3
  auth shell — chromeless, no sidebar, no global topbar.
  """
  use HuddlzWeb, :live_view

  alias AshAuthentication.Errors.AuthenticationFailed
  alias AshPhoenix.Form
  alias AshRateLimiter.LimitExceeded
  alias Huddlz.Accounts.User
  alias HuddlzWeb.AuthLive.Components
  alias HuddlzWeb.AuthReturnTo
  alias HuddlzWeb.FormFocus

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.auth_shell flash={@flash}>
      <h1>Sign in</h1>
      <p class="lede">{welcome(@return_to)}</p>

      <.form
        for={@password_form}
        id="password-sign-in-form"
        phx-submit="sign_in_with_password"
        phx-change="validate_password"
        action={AuthReturnTo.path("/auth/user/password/sign_in", @return_to)}
        method="post"
        novalidate
        class="auth-card"
      >
        <div class="form-grid">
          <.input
            field={@password_form[:email]}
            type="email"
            label="Email"
            autocomplete="email"
          />
          <.input
            field={@password_form[:password]}
            type="password"
            label="Password"
            autocomplete="current-password"
          />
        </div>
        <div class="form-foot">
          <button type="submit" class="btn-primary" phx-disable-with="Signing in...">
            Sign in
          </button>
        </div>
      </.form>

      <Components.sign_in_token_form token={@sign_in_token} return_to={@return_to} />

      <div class="auth-aside">
        <.link navigate={AuthReturnTo.path(~p"/reset", @return_to)}>Forgot your password?</.link>
      </div>
      <div class="auth-aside">
        New here? <.link navigate={AuthReturnTo.path(~p"/register", @return_to)}>Join huddlz</.link>
      </div>
    </Layouts.auth_shell>
    """
  end

  # Someone following an emailed invitation hears that this is on the way to it.
  defp welcome("/invitations/" <> _), do: "Sign in or join to see your invitation."
  defp welcome(_return_to), do: "Good to see you again."

  @impl true
  def mount(params, _session, socket) do
    password_form =
      Form.for_action(User, :sign_in_with_password,
        as: "user",
        actor: socket.assigns[:current_user],
        context: Components.password_context(),
        transform_errors: &form_error/2
      )

    {:ok,
     socket
     |> assign(:page_title, "Sign in")
     |> assign(:body_class, "is-auth")
     |> assign(:password_form, to_form(password_form))
     |> assign(:return_to, AuthReturnTo.validate(params["return_to"]))
     |> assign(:sign_in_token, nil)}
  end

  @impl true
  def handle_event("validate_password", %{"user" => params}, socket),
    do: {:noreply, update(socket, :password_form, &Form.validate(&1, params))}

  def handle_event("sign_in_with_password", %{"user" => params}, socket) do
    form = Form.validate(socket.assigns.password_form.source, params)

    with true <- form.valid?,
         {:ok, user} <- Form.submit(form, params: nil, read_one?: true) do
      {:noreply, assign(socket, :sign_in_token, user.__metadata__.token)}
    else
      false ->
        {:noreply, refuse(socket, form)}

      {:error, form} ->
        {:noreply, refuse(socket, form)}
    end
  end

  defp form_error(_query, %AuthenticationFailed{}),
    do: {:password, "Incorrect email or password.", []}

  defp form_error(_query, %LimitExceeded{}),
    do: {:password, "Too many tries. Wait a few minutes, then try again.", []}

  defp form_error(_query, error), do: error

  defp refuse(socket, form) do
    form = Form.clear_value(form, :password)
    # Keep the submitted field visible to LiveView's used-input tracking.
    form = %{form | params: Map.put(form.params, "password", "")}

    socket
    |> assign(:password_form, to_form(form))
    |> FormFocus.first_error("password-sign-in-form")
  end
end
