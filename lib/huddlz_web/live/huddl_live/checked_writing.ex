defmodule HuddlzWeb.HuddlLive.CheckedWriting do
  @moduledoc """
  What writing an update and writing in the chat have in common: the words are read
  by an AI before they go out, and the writer agrees to that first.

  The page mounts this module to answer the agreement's events and renders
  `<.agreement_dialog>` once.
  """
  use HuddlzWeb, :html

  import HuddlzWeb.Components.Input, only: [textarea: 1]
  import HuddlzWeb.Components.RulesCheckAgreement
  import Phoenix.LiveView

  alias AshPhoenix.Form
  alias AshRateLimiter.LimitExceeded
  alias Huddlz.Accounts
  alias Huddlz.Communities
  alias Huddlz.Communities.Group
  alias Huddlz.RulesCheck
  alias Huddlz.RulesCheck.NotSent
  alias Phoenix.LiveView.JS

  @doc "The events that write, which a page asks people to confirm their address for."
  def writing_events, do: ~w(agree_to_check)

  def on_mount(:default, _params, _session, socket) do
    {:cont,
     socket
     |> assign(:asking_to_agree, nil)
     |> attach_hook(:rules_check_agreement, :handle_event, &handle_event/3)}
  end

  defp handle_event("agree_to_check", _params, %{assigns: %{current_user: user}} = socket) do
    case Accounts.agree_to_rules_check(user, actor: user) do
      {:ok, %{rules_check_agreed_at: agreed_at}} ->
        {:halt, socket |> assign(:asking_to_agree, nil) |> assign_agreed_at(agreed_at)}

      {:error, _error} ->
        {:halt, put_flash(socket, :error, "Couldn't save that. Please try again.")}
    end
  end

  defp handle_event("decline_check", _params, socket),
    do: {:halt, assign(socket, :asking_to_agree, nil)}

  defp handle_event(_event, _params, socket), do: {:cont, socket}

  @doc "Asks the person to agree. `return_focus` is where the cursor goes afterwards."
  def ask_to_agree(socket, return_focus),
    do: socket |> assign(:asking_to_agree, return_focus) |> assign_agreed_at(nil)

  defp assign_agreed_at(socket, agreed_at),
    do: update(socket, :current_user, &%{&1 | rules_check_agreed_at: agreed_at})

  @doc "Whether updates and messages can still be written about the huddl."
  def open?(huddl),
    do: huddl.takes_messages and Group.active?(huddl.group) and RulesCheck.configured?()

  def new_form(resource, name, huddl, user) do
    resource
    |> Form.for_create(:send,
      as: name,
      actor: user,
      domain: Communities,
      transform_params: fn _form, params, _phase -> Map.put(params, "huddl_id", huddl.id) end,
      transform_errors: &form_error/2
    )
    |> to_form()
  end

  defp form_error(_changeset, %LimitExceeded{}),
    do: {:body, "You've written a lot in the past hour. Try again later.", []}

  defp form_error(_changeset, %{field: :huddl_id} = error), do: %{error | field: :body}
  defp form_error(_changeset, error), do: error

  @doc "Sends what's in the form beside the page, since reading the words takes seconds."
  def send_words(socket, task, form),
    do: socket |> clear_flash() |> start_async(task, fn -> Form.submit(form, params: nil) end)

  @doc "Tells the writer why their words didn't go out. The form keeps what they wrote."
  def not_written(socket, {:ok, {:error, form}}, form_key, return_focus) do
    cond do
      not_sent?(form, :not_agreed) -> ask_to_agree(socket, return_focus)
      Form.errors(form)[:body] -> assign(socket, form_key, form)
      true -> went_wrong(socket)
    end
  end

  def not_written(socket, {:exit, _reason}, _form_key, _return_focus), do: went_wrong(socket)

  defp went_wrong(socket),
    do: put_flash(socket, :error, "Something went wrong and it wasn't sent. Please try again.")

  defp not_sent?(form, reason),
    do: Enum.any?(Form.raw_errors(form), &match?(%NotSent{reason: ^reason}, &1))

  @doc "When something was sent, in the huddl's time zone."
  def sent_at(%{sent_at: sent_at}, huddl) do
    sent_at
    |> DateTime.shift_zone!(huddl.time_zone)
    |> Calendar.strftime("%a, %b %-d · %-I:%M %p")
  end

  # ── writing ─────────────────────────────────────────────────────────

  attr :name, :string, required: true, doc: "what's being written, as in `send_<name>`"
  attr :form, :any, required: true
  attr :sending?, :boolean, required: true
  attr :label, :string, required: true
  attr :help, :string, default: nil
  attr :placeholder, :string, required: true
  attr :maxlength, :string, required: true
  attr :send_label, :string, required: true

  def words_form(assigns) do
    assigns = assign(assigns, :asks?, not_sent?(assigns.form, :ask))

    ~H"""
    <.form
      for={@form}
      id={"#{@name}-form"}
      class="update-form"
      phx-change={"draft_#{@name}"}
      phx-submit={"send_#{@name}"}
    >
      <.textarea
        field={@form[:body]}
        label={@label}
        help={@help}
        placeholder={@placeholder}
        rows="2"
        maxlength={@maxlength}
        readonly={@sending?}
        phx-debounce="200"
      />
      <div class="update-actions">
        <.button
          type="submit"
          id={"send-#{@name}"}
          variant={:primary}
          name={@asks? && "#{@name}[send_as_is]"}
          value={@asks? && "true"}
          disabled={@sending?}
        >
          {send_label(@sending?, @asks?, @send_label)}
        </.button>
        <span :if={@sending?} class="updates-quiet" role="status">
          An AI is reading it first. This usually takes a few seconds.
        </span>
      </div>
    </.form>
    """
  end

  defp send_label(true, _asks?, _label), do: "Checking…"
  defp send_label(_sending?, true, _label), do: "Send it as it is"
  defp send_label(_sending?, _asks?, label), do: label

  # ── agreeing ────────────────────────────────────────────────────────

  attr :return_focus, :string, required: true

  def agreement_dialog(assigns) do
    ~H"""
    <.modal
      id="rules-check-dialog"
      show
      on_cancel={JS.push("decline_check")}
      return_focus={@return_focus}
    >
      <h2 id="rules-check-dialog-title" class="check-title">An AI reads it before it's sent</h2>
      <.rules_check_points id="rules-check-dialog-points" />
      <p class="check-later">
        You can turn this off in your profile. Then you can't write to people here.
      </p>
      <div class="delete-confirm-actions">
        <.button variant={:muted} id="decline-rules-check" phx-click="decline_check">
          Not now
        </.button>
        <.button variant={:primary} id="agree-to-rules-check" phx-click="agree_to_check">
          Agree and continue
        </.button>
      </div>
    </.modal>
    """
  end
end
