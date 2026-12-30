defmodule HuddlzWeb.HuddlLive.Updates do
  @moduledoc """
  The Updates section of a huddl's page: organizers write there, people going read
  there, and everyone else sees how many there are.

  The page mounts this module to answer the section's events, calls
  `assign_updates/2` whenever it loads the huddl, and renders `<.updates>` where the
  section goes and `<.update_dialogs>` once.

  Reading someone's words takes seconds, so sending runs beside the page.
  """
  use HuddlzWeb, :html

  import HuddlzWeb.Components.Input, only: [textarea: 1]
  import HuddlzWeb.Components.RulesCheckAgreement
  import Phoenix.LiveView

  alias AshPhoenix.Form
  alias AshRateLimiter.LimitExceeded
  alias Huddlz.Accounts
  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.{Group, HuddlUpdate}
  alias Huddlz.RulesCheck
  alias Huddlz.RulesCheck.NotSent
  alias Phoenix.LiveView.JS

  @doc "The events that write, which a page asks people to confirm their address for."
  def writing_events, do: ~w(write_update agree_to_check send_update remove_update)

  def on_mount(:default, _params, _session, socket) do
    {:cont,
     socket
     |> assign(updates: [], update_form: nil, sending_update?: false, update_dialog: nil)
     |> attach_hook(:updates, :handle_event, &handle_event/3)
     |> attach_hook(:updates, :handle_async, &handle_async/3)}
  end

  @doc "Loads what the viewer may see and do. What they've written so far is left alone."
  def assign_updates(socket, huddl) do
    %{current_user: user, update_form: form} = socket.assigns

    assign(socket,
      updates: Communities.list_huddl_updates!(huddl.id, actor: user, load: [:author_name]),
      update_form: if(can_write?(huddl, user), do: form || new_form(huddl, user))
    )
  end

  defp can_write?(_huddl, nil), do: false

  defp can_write?(huddl, user) do
    huddl.takes_updates and Group.active?(huddl.group) and RulesCheck.configured?() and
      Communities.can_send_huddl_update?(user, huddl.id, "")
  end

  defp new_form(huddl, user) do
    HuddlUpdate
    |> Form.for_create(:send,
      as: "update",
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

  # ── events ──────────────────────────────────────────────────────────

  defp handle_event("write_update", _params, socket),
    do: {:halt, assign(socket, :update_dialog, :agree)}

  defp handle_event("close_update_dialog", _params, socket),
    do: {:halt, assign(socket, :update_dialog, nil)}

  defp handle_event("agree_to_check", _params, %{assigns: %{current_user: user}} = socket) do
    case Accounts.agree_to_rules_check(user, actor: user) do
      {:ok, %{rules_check_agreed_at: agreed_at}} ->
        {:halt, socket |> assign(:update_dialog, nil) |> assign_agreed_at(agreed_at)}

      {:error, _error} ->
        {:halt, put_flash(socket, :error, "Couldn't save that. Please try again.")}
    end
  end

  defp handle_event("draft_update", %{"update" => params}, socket),
    do: {:halt, update(socket, :update_form, &Form.validate(&1, params))}

  defp handle_event("send_update", %{"update" => params}, socket) do
    form = Form.validate(socket.assigns.update_form, params)

    {:halt,
     socket
     |> clear_flash()
     |> assign(update_form: form, sending_update?: true)
     |> start_async(:send_update, fn -> Form.submit(form, params: params) end)}
  end

  defp handle_event("confirm_remove_update", %{"id" => id}, socket) do
    update = Enum.find(socket.assigns.updates, &(&1.id == id))
    {:halt, assign(socket, :update_dialog, update && {:remove, update})}
  end

  # The page reloads its updates when it hears that one was removed.
  defp handle_event("remove_update", _params, socket) do
    socket =
      with {:remove, update} <- socket.assigns.update_dialog,
           {:error, _error} <-
             Communities.remove_huddl_update(update, actor: socket.assigns.current_user) do
        put_flash(socket, :error, "Couldn't remove that update. Please try again.")
      else
        _removed -> socket
      end

    {:halt, assign(socket, :update_dialog, nil)}
  end

  defp handle_event(_event, _params, socket), do: {:cont, socket}

  defp handle_async(:send_update, result, socket),
    do: {:halt, socket |> assign(:sending_update?, false) |> answer(result)}

  defp handle_async(_name, _result, socket), do: {:cont, socket}

  # The page reloads its updates when it hears that one was sent.
  defp answer(%{assigns: %{huddl: huddl, current_user: user}} = socket, {:ok, {:ok, _update}}),
    do: socket |> assign(:update_form, new_form(huddl, user)) |> put_flash(:info, "Update sent.")

  defp answer(socket, {:ok, {:error, form}}) do
    cond do
      not_sent?(form, :not_agreed) ->
        socket |> assign(:update_dialog, :agree) |> assign_agreed_at(nil)

      Form.errors(form)[:body] ->
        assign(socket, :update_form, form)

      true ->
        went_wrong(socket)
    end
  end

  defp answer(socket, {:exit, _reason}), do: went_wrong(socket)

  defp went_wrong(socket),
    do: put_flash(socket, :error, "Something went wrong and it wasn't sent. Please try again.")

  defp assign_agreed_at(socket, agreed_at),
    do: update(socket, :current_user, &%{&1 | rules_check_agreed_at: agreed_at})

  defp not_sent?(form, reason),
    do: Enum.any?(Form.raw_errors(form), &match?(%NotSent{reason: ^reason}, &1))

  # ── the section ─────────────────────────────────────────────────────

  attr :huddl, :map, required: true
  attr :updates, :list, required: true
  attr :form, :any, required: true, doc: "nil for someone who can't write here"
  attr :sending?, :boolean, required: true
  attr :attendance, :atom, required: true
  attr :current_user, :map, required: true

  def updates(assigns) do
    assigns = assign(assigns, :agreed?, User.agreed_to_rules_check?(assigns.current_user))

    ~H"""
    <section
      :if={@form || @huddl.update_count > 0}
      id="huddl-updates"
      class="huddl-updates"
      aria-labelledby="huddl-updates-title"
    >
      <div class="updates-head">
        <h2 id="huddl-updates-title">Updates</h2>
        <.button
          :if={@form && not @agreed?}
          id="write-update"
          variant={:primary}
          phx-click="write_update"
        >
          <.icon name="hero-megaphone" class="size-4" /> Write an update
        </.button>
      </div>

      <.composer
        :if={@form && @agreed?}
        form={@form}
        sending?={@sending?}
        reach={@huddl.rsvp_count - if(@attendance == :attending, do: 1, else: 0)}
      />

      <p :if={@form && not @agreed? && @updates == []} class="updates-quiet">
        Tell the people who RSVPd something they need to know. Only they and the organizers can read it.
      </p>

      <ul :if={@updates != []} class="updates-list">
        <li :for={update <- @updates} id={"update-#{update.id}"} class="update">
          <.icon name="hero-megaphone" class="size-5 update-icon" />
          <div class="update-copy">
            <header>
              <strong>{update.author_name}</strong>
              <time datetime={DateTime.to_iso8601(update.sent_at)}>{sent_at(update, @huddl)}</time>
            </header>
            <p id={"update-words-of-#{update.id}"} class="update-words">{update.body}</p>
          </div>
          <button
            :if={@huddl.viewer_organizes_group and Group.active?(@huddl.group)}
            type="button"
            id={"remove-update-#{update.id}"}
            class="update-remove"
            phx-click={JS.push_focus() |> JS.push("confirm_remove_update")}
            phx-value-id={update.id}
            aria-label={"Remove #{update.author_name}'s update from #{sent_at(update, @huddl)}"}
            aria-describedby={"update-words-of-#{update.id}"}
          >
            <.icon name="hero-trash" class="size-4" />
          </button>
        </li>
      </ul>

      <div :if={not @huddl.updates_visible} class="updates-locked">
        <p>
          <strong>{ngettext(
            "1 update for people who RSVPd",
            "%{count} updates for people who RSVPd",
            @huddl.update_count
          )}</strong>
        </p>
        <p class="updates-quiet">
          {ngettext(
            "Only they and the organizers can read it.",
            "Only they and the organizers can read them.",
            @huddl.update_count
          )}
        </p>
      </div>
    </section>
    """
  end

  defp sent_at(update, huddl) do
    update.sent_at
    |> DateTime.shift_zone!(huddl.time_zone)
    |> Calendar.strftime("%a, %b %-d · %-I:%M %p")
  end

  # ── writing ─────────────────────────────────────────────────────────

  attr :form, :any, required: true
  attr :sending?, :boolean, required: true
  attr :reach, :integer, required: true, doc: "how many people the update goes to"

  defp composer(assigns) do
    assigns = assign(assigns, :asks?, not_sent?(assigns.form, :ask))

    ~H"""
    <.form
      for={@form}
      id="update-form"
      class="update-form"
      phx-change="draft_update"
      phx-submit="send_update"
    >
      <.textarea
        field={@form[:body]}
        label="Your update"
        help={reach_copy(@reach)}
        placeholder="What do people need to know?"
        rows="2"
        maxlength="2000"
        readonly={@sending?}
        phx-debounce="200"
      />
      <div class="update-actions">
        <.button
          type="submit"
          id="send-update"
          variant={:primary}
          name={@asks? && "update[send_as_is]"}
          value={@asks? && "true"}
          disabled={@sending?}
        >
          {send_label(@sending?, @asks?, @reach)}
        </.button>
        <span :if={@sending?} class="updates-quiet" role="status">
          An AI is reading it first. This usually takes a few seconds.
        </span>
      </div>
    </.form>
    """
  end

  defp send_label(true, _asks?, _reach), do: "Checking…"
  defp send_label(_sending?, true, _reach), do: "Send it as it is"
  defp send_label(_sending?, _asks?, 0), do: "Post update"

  defp send_label(_sending?, _asks?, reach),
    do: ngettext("Send to 1 person", "Send to %{count} people", reach)

  defp reach_copy(0), do: "Nobody else has RSVPd yet. Anyone who does can read it here."

  defp reach_copy(reach) do
    ngettext(
      "1 person who RSVPd gets it here, and by email or phone if they have those on.",
      "%{count} people who RSVPd get it here, and by email or phone if they have those on.",
      reach
    )
  end

  # ── dialogs ─────────────────────────────────────────────────────────

  attr :dialog, :any, required: true

  def update_dialogs(%{dialog: :agree} = assigns) do
    ~H"""
    <.modal
      id="rules-check-dialog"
      show
      on_cancel={JS.push("close_update_dialog")}
      return_focus="#update_body, #write-update"
    >
      <h2 id="rules-check-dialog-title" class="check-title">An AI reads it before it's sent</h2>
      <.rules_check_points id="rules-check-dialog-points" />
      <p class="check-later">You can turn this off in your profile. Then you can't send updates.</p>
      <div class="delete-confirm-actions">
        <.button variant={:muted} id="decline-rules-check" phx-click="close_update_dialog">
          Not now
        </.button>
        <.button variant={:primary} id="agree-to-rules-check" phx-click="agree_to_check">
          Agree and continue
        </.button>
      </div>
    </.modal>
    """
  end

  def update_dialogs(%{dialog: {:remove, update}} = assigns) do
    assigns = assign(assigns, :update, update)

    ~H"""
    <.confirm_dialog
      id="remove-update-dialog"
      title="Remove this update?"
      on_cancel="close_update_dialog"
      cancel_id="keep-update"
      cancel_label="Keep it"
      confirm_id="confirm-remove-update"
      confirm_label="Remove update"
      phx-click="remove_update"
      phx-disable-with="Removing…"
    >
      <p class="mb-2 line-clamp-2">“{@update.body}”</p>
      <p>
        People can't read it here or in their notifications any more. Emails and phone notifications already sent can't be taken back.
      </p>
    </.confirm_dialog>
    """
  end

  def update_dialogs(assigns), do: ~H""
end
