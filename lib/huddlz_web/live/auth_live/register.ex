defmodule HuddlzWeb.AuthLive.Register do
  @moduledoc """
  Registration page at `/register`. Email + display name + password. Mounted
  under the v3 auth shell — chromeless, no sidebar, no global topbar.
  """
  use HuddlzWeb, :live_view

  alias AshPhoenix.Form
  alias AshRateLimiter.LimitExceeded
  alias Huddlz.Accounts.DisplayNameGenerator
  alias Huddlz.Accounts.User
  alias Huddlz.BotCheck
  alias Huddlz.Legal
  alias HuddlzWeb.AuthFormErrors
  alias HuddlzWeb.AuthLive.Components
  alias HuddlzWeb.AuthReturnTo
  alias HuddlzWeb.FormFocus

  @doc "What the page keeps about a visitor from the request, which its socket can't see."
  def visitor(conn), do: %{"remote_ip" => conn.remote_ip}

  @impl true
  def mount(params, session, socket) do
    password_form =
      Form.for_create(User, :register_with_password,
        as: "user",
        context: Map.put(Components.password_context(), :remote_ip, session["remote_ip"]),
        transform_errors: &form_error/2,
        post_process_errors: &AuthFormErrors.post_process/3
      )

    {:ok,
     socket
     |> assign(:page_title, "Create account")
     |> assign(:body_class, "is-auth")
     |> assign(:sign_in_token, nil)
     |> assign(:return_to, AuthReturnTo.validate(params["return_to"]))
     |> assign_form(password_form)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.auth_shell flash={@flash}>
      <h1>Create your account</h1>
      <p class="lede">Join a group, RSVP to a huddl, meet some people.</p>

      <.form
        for={@form}
        id="registration-form"
        phx-change="validate"
        phx-submit="register"
        novalidate
        class="auth-card"
      >
        <div class="form-grid">
          <.input
            field={@form[:email]}
            type="email"
            label="Email"
            placeholder="you@example.com"
            autocomplete="email"
          />

          <.input
            field={@form[:display_name]}
            type="text"
            label="Display name"
            placeholder="How people will know you"
            autocomplete="name"
          />

          <button
            type="button"
            phx-click="generate_display_name"
            class="btn-secondary auth-aux-btn"
          >
            Generate random name
          </button>

          <.input
            field={@form[:password]}
            type="password"
            label="Password"
            autocomplete="new-password"
            help="At least 8 characters."
            phx-debounce="blur"
          />

          <.input
            field={@form[:password_confirmation]}
            type="password"
            label="Confirm password"
            placeholder="Type your password again"
            autocomplete="new-password"
            phx-debounce="blur"
          />

          <div class="legal-acceptance">
            <input type="hidden" name={@form[:legal_acceptance].name} value="false" />
            <label class="legal-acceptance-control" for={@form[:legal_acceptance].id}>
              <input
                type="checkbox"
                id={@form[:legal_acceptance].id}
                name={@form[:legal_acceptance].name}
                value="true"
                aria-invalid={
                  HuddlzWeb.Components.Input.visible_errors(@form[:legal_acceptance]) != [] && "true"
                }
                aria-describedby={
                  Enum.join(HuddlzWeb.Components.Input.field_error_ids(@form[:legal_acceptance]), " ")
                }
                checked={
                  Phoenix.HTML.Form.normalize_value(
                    "checkbox",
                    @form[:legal_acceptance].value
                  )
                }
              />
              <.acceptance />
            </label>
            <p class="legal-acceptance-note">Each link opens in a new tab.</p>
            <.field_errors field={@form[:legal_acceptance]} />
          </div>

          <div
            :if={BotCheck.configured?()}
            id="bot-check"
            phx-hook="BotCheck"
            phx-update="ignore"
            data-site-key={BotCheck.site_key()}
            data-field={@form[:bot_check].name}
          >
            <p hidden role="status" class="text-sm">
              The check that you're a person isn't working. Turn off any ad blocker for this page, then reload it.
            </p>
            <div></div>
          </div>
        </div>
        <div class="form-foot">
          <button type="submit" class="btn-primary" phx-disable-with="Creating account...">
            Create account
          </button>
        </div>
      </.form>

      <Components.sign_in_token_form token={@sign_in_token} return_to={@return_to} />

      <div class="auth-aside">
        Already have an account?
        <.link navigate={AuthReturnTo.path(~p"/sign-in", @return_to)}>Sign in</.link>
      </div>
    </Layouts.auth_shell>
    """
  end

  @impl true
  def handle_event("generate_display_name", _params, socket) do
    params =
      socket.assigns.form
      |> Form.params()
      |> Map.put("display_name", DisplayNameGenerator.generate())

    {:noreply, update(socket, :form, &Form.validate(&1, params))}
  end

  def handle_event("validate", %{"user" => params}, socket),
    do: {:noreply, update(socket, :form, &Form.validate(&1, params))}

  def handle_event("register", %{"user" => params}, socket) do
    form = Form.validate(socket.assigns.form.source, params)

    with true <- form.valid?,
         {:ok, person} <- Form.submit(form, params: nil) do
      {:noreply, assign(socket, :sign_in_token, person.__metadata__.token)}
    else
      false ->
        {:noreply, refuse(socket, form)}

      {:error, form} ->
        {:noreply,
         socket
         |> put_flash(:error, get_form_errors(form))
         |> push_event("new-bot-check", %{})
         |> refuse(form)}
    end
  end

  defp form_error(_changeset, %LimitExceeded{key: "auth:network_sign_ups:" <> _}) do
    {:bot_check,
     "Too many sign-ups from your network. Try again tomorrow, or reload this page on another network.",
     []}
  end

  defp form_error(_changeset, %LimitExceeded{}),
    do: {:bot_check, "Too many tries. Wait a minute, then try again.", []}

  defp form_error(_changeset, error), do: error

  @legal_links %{
    "Terms of Service" => "/terms",
    "Code of Conduct" => "/code-of-conduct",
    "Privacy Policy" => "/privacy"
  }

  # The words people agree to, with each document they name a tap away.
  defp acceptance(assigns) do
    titles = @legal_links |> Map.keys() |> Enum.map_join("|", &Regex.escape/1)

    assigns =
      assign(assigns,
        parts: Regex.split(~r/#{titles}/, Legal.acceptance_text(), include_captures: true),
        links: @legal_links
      )

    ~H"""
    <span phx-no-format><%= for part <- @parts do %><%= if path = @links[part] do %><a href={path} target="_blank" rel="noopener">{part}</a><% else %>{part}<% end %><% end %></span>
    """
  end

  defp refuse(socket, form),
    do: socket |> assign_form(form) |> FormFocus.first_error("registration-form")

  defp assign_form(socket, form) do
    assign(socket, :form, to_form(form))
  end

  defp get_form_errors(form) do
    errors = Form.errors(form)

    if Enum.any?(errors) do
      Enum.map_join(errors, ", ", fn
        {:bot_check, message} -> message
        {field, message} -> "#{Phoenix.Naming.humanize(field)}: #{message}"
      end)
    else
      "Registration failed. Please check your inputs and try again."
    end
  end
end
