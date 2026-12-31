defmodule HuddlzWeb.HuddlLive.Chat do
  @moduledoc """
  The chat on a huddl's page. Anyone signed in who can open the huddl reads and
  writes there; visitors see how many messages there are.

  The page mounts this module to answer the chat's events, calls `assign_chat/2`
  whenever it loads the huddl, and renders `<.chat>` where the chat goes and
  `<.chat_dialog>` once.
  """
  use HuddlzWeb, :html

  import HuddlzWeb.HuddlLive.CheckedWriting
  import Phoenix.LiveView

  alias AshPhoenix.Form
  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.{Group, HuddlMessage}
  alias Huddlz.Notifications
  alias HuddlzWeb.AuthReturnTo
  alias HuddlzWeb.Layouts
  alias HuddlzWeb.ReportAccount
  alias Phoenix.LiveView.JS

  # How many messages to start with, and how many more each time someone asks.
  @page 50

  # The box once they've agreed, and the button that asked until then.
  @return_focus "#message_body, #write-message"

  @loads [
    :by_organizer,
    :reported,
    :reported_by_me,
    author: [:current_profile_picture_url]
  ]

  @doc "The events that write, which a page asks people to confirm their address for."
  def writing_events, do: ~w(write_message send_message remove_message report_message)

  def on_mount(:default, _params, _session, socket) do
    {:cont,
     socket
     |> assign(messages: [], earlier_messages?: false, message_limit: @page)
     |> assign(message_form: nil, sending_message?: false, message_dialog: nil)
     |> assign(:reading_chat?, true)
     |> attach_hook(:chat, :handle_event, &handle_event/3)
     |> attach_hook(:chat, :handle_async, &handle_async/3)
     |> attach_hook(:chat, :handle_info, &handle_info/2)}
  end

  @doc "Loads what the viewer may see and do. What they've written so far is left alone."
  def assign_chat(%{assigns: %{current_user: nil}} = socket, _huddl), do: socket

  def assign_chat(%{assigns: %{current_user: user, message_form: form}} = socket, huddl) do
    can_write? = open?(huddl) and Communities.can_send_huddl_message?(user, huddl.id, "")

    socket
    |> assign(:message_form, if(can_write?, do: form || new_form(huddl, user)))
    |> load_messages(huddl)
  end

  defp new_form(huddl, user), do: new_form(HuddlMessage, "message", huddl, user)

  defp load_messages(%{assigns: %{current_user: user, message_limit: limit}} = socket, huddl) do
    # One more than there's room for says whether there are earlier ones.
    messages =
      Communities.list_huddl_messages!(huddl.id,
        actor: user,
        load: @loads,
        query: [limit: limit + 1]
      )

    socket
    |> assign(:messages, messages |> Enum.take(limit) |> Enum.reverse())
    |> assign(:earlier_messages?, length(messages) > limit)
    |> mark_seen(huddl)
  end

  # What arrives while someone is looking at the page isn't news to them.
  defp mark_seen(%{assigns: %{reading_chat?: true, current_user: user}} = socket, huddl) do
    if connected?(socket), do: Notifications.mark_seen(user, :chat_messages, huddl.id)
    socket
  end

  defp mark_seen(socket, _huddl), do: socket

  # ── events ──────────────────────────────────────────────────────────

  defp handle_info({:chat_changed, _id}, %{assigns: %{current_user: nil}} = socket),
    do: {:halt, socket}

  defp handle_info({:chat_changed, _id}, socket),
    do: {:halt, load_messages(socket, socket.assigns.huddl)}

  defp handle_info(_message, socket), do: {:cont, socket}

  defp handle_event("leave_chat", _params, socket),
    do: {:halt, assign(socket, :reading_chat?, false)}

  defp handle_event("read_chat", _params, socket),
    do: {:halt, socket |> assign(:reading_chat?, true) |> mark_seen(socket.assigns.huddl)}

  defp handle_event("show_earlier_messages", _params, socket) do
    {:halt,
     socket |> update(:message_limit, &(&1 + @page)) |> load_messages(socket.assigns.huddl)}
  end

  defp handle_event("write_message", _params, socket),
    do: {:halt, ask_to_agree(socket, @return_focus)}

  defp handle_event("draft_message", %{"message" => params}, socket),
    do: {:halt, update(socket, :message_form, &Form.validate(&1, params))}

  defp handle_event("send_message", %{"message" => params}, socket) do
    form = Form.validate(socket.assigns.message_form, params)

    {:halt,
     socket
     |> assign(message_form: form, sending_message?: true)
     |> send_words(:send_message, form)}
  end

  defp handle_event("confirm_" <> action, %{"id" => id}, socket)
       when action in ["remove_message", "report_message"] do
    message = Enum.find(socket.assigns.messages, &(&1.id == id))
    {:halt, assign(socket, :message_dialog, message && {action, message})}
  end

  defp handle_event("close_message_dialog", _params, socket),
    do: {:halt, assign(socket, :message_dialog, nil)}

  defp handle_event(action, _params, socket)
       when action in ["remove_message", "report_message"] do
    %{message_dialog: dialog, current_user: user, huddl: huddl} = socket.assigns

    socket =
      with {^action, message} <- dialog,
           {:error, _error} <- act_on(action, message, user) do
        put_flash(socket, :error, "That didn't work. Please try again.")
      else
        _done -> load_messages(socket, huddl)
      end

    {:halt, assign(socket, :message_dialog, nil)}
  end

  defp handle_event(_event, _params, socket), do: {:cont, socket}

  defp act_on("remove_message", message, user),
    do: Communities.remove_huddl_message(message, actor: user)

  defp act_on("report_message", message, user),
    do: Communities.report_huddl_message(message.id, actor: user)

  defp handle_async(:send_message, result, socket),
    do: {:halt, socket |> assign(:sending_message?, false) |> answer(result)}

  defp handle_async(_name, _result, socket), do: {:cont, socket}

  # The page reloads the chat when it hears that a message was sent.
  defp answer(%{assigns: %{huddl: huddl, current_user: user}} = socket, {:ok, {:ok, _message}}),
    do: assign(socket, :message_form, new_form(huddl, user))

  defp answer(socket, result), do: not_written(socket, result, :message_form, @return_focus)

  # ── the chat ────────────────────────────────────────────────────────

  attr :huddl, :map, required: true
  attr :messages, :list, required: true
  attr :earlier?, :boolean, required: true
  attr :form, :any, required: true, doc: "nil for someone who can't write here"
  attr :sending?, :boolean, required: true
  attr :current_user, :map, required: true
  attr :return_to, :string, required: true

  def chat(%{current_user: nil} = assigns) do
    ~H"""
    <section
      :if={@huddl.message_count > 0}
      id="huddl-chat"
      class="huddl-chat"
      aria-labelledby="huddl-chat-title"
    >
      <div class="updates-head">
        <h2 id="huddl-chat-title">Chat</h2>
      </div>
      <div class="updates-locked">
        <p>
          <strong>
            {ngettext(
              "1 message about this huddl",
              "%{count} messages about this huddl",
              @huddl.message_count
            )}
          </strong>
        </p>
        <div class="update-actions">
          <.button variant={:primary} navigate={AuthReturnTo.path(~p"/sign-in", @return_to)}>
            Sign in to read and reply
          </.button>
        </div>
      </div>
    </section>
    """
  end

  def chat(assigns) do
    assigns = assign(assigns, :agreed?, User.agreed_to_rules_check?(assigns.current_user))

    ~H"""
    <section
      :if={@form || @messages != []}
      id="huddl-chat"
      class="huddl-chat"
      aria-labelledby="huddl-chat-title"
      phx-window-focus="read_chat"
      phx-window-blur="leave_chat"
    >
      <div class="updates-head">
        <h2 id="huddl-chat-title">Chat</h2>
      </div>
      <p :if={@form} class="updates-quiet">
        Anyone signed in who can open this huddl can read and write here.
      </p>

      <.button :if={@earlier?} id="show-earlier-messages" phx-click="show_earlier_messages">
        Show earlier messages
      </.button>
      <ol :if={@messages != []} class="messages">
        <li :for={message <- @messages} id={"message-#{message.id}"} class="message">
          <p :if={message.reported_by_me} class="updates-quiet">
            You reported this message, so it's hidden for you.
          </p>
          <.message
            :if={not message.reported_by_me}
            message={message}
            huddl={@huddl}
            current_user={@current_user}
          />
        </li>
      </ol>

      <.words_form
        :if={@form && @agreed?}
        name="message"
        form={@form}
        sending?={@sending?}
        label="Your message"
        placeholder="Ask something, or help someone out"
        maxlength="1000"
        send_label="Send"
      />
      <.button
        :if={@form && not @agreed?}
        id="write-message"
        variant={:primary}
        phx-click="write_message"
      >
        Write a message
      </.button>
      <Layouts.confirmation_required
        :if={is_nil(@current_user.confirmed_at) && @huddl.takes_messages}
        action="write in the chat"
      />
    </section>
    """
  end

  attr :message, :map, required: true
  attr :huddl, :map, required: true
  attr :current_user, :map, required: true

  defp message(assigns) do
    ~H"""
    <.person_mark user={@message.author} />
    <div class="message-copy">
      <header>
        <strong>{@message.author.display_name}</strong>
        <.pill :if={@message.by_organizer} variant={:cyan}>Organizer</.pill>
        <.pill :if={@message.reported} variant={:warn}>Reported</.pill>
        <time datetime={DateTime.to_iso8601(@message.sent_at)}>{sent_at(@message, @huddl)}</time>
      </header>
      <p class="update-words">{@message.body}</p>
    </div>
    <.message_action
      :if={Group.active?(@huddl.group)}
      message={@message}
      huddl={@huddl}
      current_user={@current_user}
    />
    """
  end

  # Writers take back their own, organizers remove any, and anyone else reports: to
  # the organizers, or to huddlz staff when an organizer wrote it.
  defp message_action(%{message: %{author_id: id}, current_user: %{id: id}} = assigns) do
    ~H"""
    <button
      type="button"
      class="message-action"
      phx-click={JS.push_focus() |> JS.push("confirm_remove_message")}
      phx-value-id={@message.id}
      aria-label={"Delete your message: #{@message.body}"}
    >
      Delete
    </button>
    """
  end

  defp message_action(%{huddl: %{viewer_organizes_group: true}} = assigns) do
    ~H"""
    <button
      type="button"
      class="message-action"
      phx-click={JS.push_focus() |> JS.push("confirm_remove_message")}
      phx-value-id={@message.id}
      aria-label={"Remove #{@message.author.display_name}'s message: #{@message.body}"}
    >
      Remove
    </button>
    """
  end

  defp message_action(%{message: %{by_organizer: true}} = assigns) do
    ~H"""
    <button
      :if={
        ReportAccount.offer?(
          @current_user,
          @message.author_id,
          User.suspended?(@message.author)
        )
      }
      type="button"
      class="message-action"
      phx-click="open_report"
      phx-value-user-id={@message.author_id}
      phx-value-source-type="huddl"
      phx-value-source-id={@huddl.id}
      phx-value-details={@message.body}
      aria-label={"Report #{@message.author.display_name}'s message: #{@message.body}"}
    >
      Report
    </button>
    """
  end

  defp message_action(assigns) do
    ~H"""
    <button
      type="button"
      class="message-action"
      phx-click={JS.push_focus() |> JS.push("confirm_report_message")}
      phx-value-id={@message.id}
      aria-label={"Report #{@message.author.display_name}'s message: #{@message.body}"}
    >
      Report
    </button>
    """
  end

  # ── dialogs ─────────────────────────────────────────────────────────

  attr :dialog, :any, required: true
  attr :current_user, :map, required: true

  def chat_dialog(%{dialog: {action, message}, current_user: user} = assigns) do
    assigns =
      assigns
      |> assign(action: action, message: message)
      |> assign(copy(action, message.author_id == user.id))

    ~H"""
    <.confirm_dialog
      id="message-dialog"
      title={@title}
      on_cancel="close_message_dialog"
      cancel_id="close-message-dialog"
      cancel_label="Cancel"
      confirm_id="confirm-message-dialog"
      confirm_label={@confirm}
      phx-click={@action}
      phx-disable-with="One moment…"
    >
      <p class="mb-2 line-clamp-2">“{@message.body}”</p>
      <p>{@explains}</p>
    </.confirm_dialog>
    """
  end

  defp copy("remove_message", true) do
    [
      title: "Delete your message?",
      confirm: "Delete message",
      explains: "It's gone for everyone, and can't be brought back."
    ]
  end

  defp copy("remove_message", false) do
    [
      title: "Remove this message?",
      confirm: "Remove message",
      explains: "It's gone for everyone, and can't be brought back."
    ]
  end

  defp copy("report_message", _mine?) do
    [
      title: "Report this message?",
      confirm: "Report message",
      explains:
        "The group's organizers will look at it. We don't tell them who reported it, and it's hidden for you from now on."
    ]
  end
end
