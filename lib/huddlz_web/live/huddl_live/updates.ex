defmodule HuddlzWeb.HuddlLive.Updates do
  @moduledoc """
  The Updates section of a huddl's page: organizers write there, people going read
  there, and everyone else sees how many there are.

  The page mounts this module to answer the section's events, calls
  `assign_updates/2` whenever it loads the huddl, and renders `<.updates>` where the
  section goes and `<.remove_update_dialog>` once.
  """
  use HuddlzWeb, :html

  import HuddlzWeb.HuddlLive.CheckedWriting
  import Phoenix.LiveView

  alias AshPhoenix.Form
  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.{Group, HuddlUpdate}
  alias Phoenix.LiveView.JS

  # The box once they've agreed, and the button that asked until then.
  @return_focus "#update_body, #write-update"

  @doc "The events that write, which a page asks people to confirm their address for."
  def writing_events, do: ~w(write_update send_update remove_update)

  def on_mount(:default, _params, _session, socket) do
    {:cont,
     socket
     |> assign(updates: [], update_form: nil, sending_update?: false, removing_update: nil)
     |> attach_hook(:updates, :handle_event, &handle_event/3)
     |> attach_hook(:updates, :handle_async, &handle_async/3)}
  end

  @doc "Loads what the viewer may see and do. What they've written so far is left alone."
  def assign_updates(socket, huddl) do
    %{current_user: user, update_form: form} = socket.assigns

    assign(socket,
      updates: Communities.list_huddl_updates!(huddl.id, actor: user, load: [:author_name]),
      update_form:
        if(can_write?(huddl, user), do: form || new_form(HuddlUpdate, "update", huddl, user))
    )
  end

  defp can_write?(_huddl, nil), do: false

  defp can_write?(huddl, user),
    do: open?(huddl) and Communities.can_send_huddl_update?(user, huddl.id, "")

  # ── events ──────────────────────────────────────────────────────────

  defp handle_event("write_update", _params, socket),
    do: {:halt, ask_to_agree(socket, @return_focus)}

  defp handle_event("draft_update", %{"update" => params}, socket),
    do: {:halt, update(socket, :update_form, &Form.validate(&1, params))}

  defp handle_event("send_update", %{"update" => params}, socket) do
    form = Form.validate(socket.assigns.update_form, params)

    {:halt,
     socket
     |> assign(update_form: form, sending_update?: true)
     |> send_words(:send_update, form)}
  end

  defp handle_event("confirm_remove_update", %{"id" => id}, socket),
    do:
      {:halt, assign(socket, :removing_update, Enum.find(socket.assigns.updates, &(&1.id == id)))}

  defp handle_event("keep_update", _params, socket),
    do: {:halt, assign(socket, :removing_update, nil)}

  # The page reloads its updates when it hears that one was removed.
  defp handle_event("remove_update", _params, socket) do
    socket =
      with %HuddlUpdate{} = update <- socket.assigns.removing_update,
           {:error, _error} <-
             Communities.remove_huddl_update(update, actor: socket.assigns.current_user) do
        put_flash(socket, :error, "Couldn't remove that update. Please try again.")
      else
        _removed -> socket
      end

    {:halt, assign(socket, :removing_update, nil)}
  end

  defp handle_event(_event, _params, socket), do: {:cont, socket}

  defp handle_async(:send_update, result, socket),
    do: {:halt, socket |> assign(:sending_update?, false) |> answer(result)}

  defp handle_async(_name, _result, socket), do: {:cont, socket}

  # The page reloads its updates when it hears that one was sent.
  defp answer(%{assigns: %{huddl: huddl, current_user: user}} = socket, {:ok, {:ok, _update}}) do
    socket
    |> assign(:update_form, new_form(HuddlUpdate, "update", huddl, user))
    |> put_flash(:info, "Update sent.")
  end

  defp answer(socket, result), do: not_written(socket, result, :update_form, @return_focus)

  # ── the section ─────────────────────────────────────────────────────

  attr :huddl, :map, required: true
  attr :updates, :list, required: true
  attr :form, :any, required: true, doc: "nil for someone who can't write here"
  attr :sending?, :boolean, required: true
  attr :attendance, :atom, required: true
  attr :current_user, :map, required: true

  def updates(assigns) do
    assigns =
      assign(assigns,
        agreed?: User.agreed_to_rules_check?(assigns.current_user),
        reach: assigns.huddl.rsvp_count - if(assigns.attendance == :attending, do: 1, else: 0)
      )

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

      <.words_form
        :if={@form && @agreed?}
        name="update"
        form={@form}
        sending?={@sending?}
        label="Your update"
        help={reach_copy(@reach)}
        placeholder="What do people need to know?"
        maxlength="2000"
        send_label={send_label(@reach)}
      />

      <p :if={@form && not @agreed? && @updates == []} class="updates-quiet">
        Tell the people who RSVPd something they need to know. Only they and the organizers can read it.
      </p>

      <ul :if={@updates != []} class="updates-list" data-live-list>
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

  defp send_label(0), do: "Post update"
  defp send_label(reach), do: ngettext("Send to 1 person", "Send to %{count} people", reach)

  defp reach_copy(0), do: "Nobody else has RSVPd yet. Anyone who does can read it here."

  defp reach_copy(reach) do
    ngettext(
      "1 person who RSVPd gets it here, and by email or phone if they have those on.",
      "%{count} people who RSVPd get it here, and by email or phone if they have those on.",
      reach
    )
  end

  attr :update, :map, required: true

  def remove_update_dialog(assigns) do
    ~H"""
    <.confirm_dialog
      id="remove-update-dialog"
      title="Remove this update?"
      on_cancel="keep_update"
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
end
