defmodule HuddlzWeb.HuddlLive.Chat do
  @moduledoc """
  The chat on a huddl's page. Anyone signed in who can open the huddl reads and
  writes there; visitors see how many messages there are.

  The page mounts this module to answer the chat's events, calls `assign_chat/2`
  whenever it loads the huddl, and renders `<.chat>` where the chat goes,
  `<.chat_paused>` at the top for someone whose chat is paused, and `<.chat_dialog>`
  once.
  """
  use HuddlzWeb, :html

  import HuddlzWeb.HuddlLive.CheckedWriting
  import Phoenix.LiveView

  alias AshPhoenix.Form
  alias Huddlz.Accounts.AccountReport.Reason
  alias Huddlz.Accounts.Checks.ChatPaused
  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.{Group, HuddlMessage, HuddlMessageReport}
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
    :reported_as,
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
     |> assign(reading_chat?: false, chat_paused?: false)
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
    |> assign(:chat_paused?, not can_write? and open?(huddl) and ChatPaused.paused?(user))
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
    Notifications.mark_seen(user, :chat_messages, huddl.id)
    socket
  end

  defp mark_seen(socket, _huddl), do: socket

  # ── events ──────────────────────────────────────────────────────────

  defp handle_info({:chat_changed, _id}, %{assigns: %{current_user: nil}} = socket),
    do: {:halt, socket}

  # What changed may be that the viewer's own chat is paused.
  defp handle_info({:chat_changed, _id}, socket),
    do: {:halt, assign_chat(socket, socket.assigns.huddl)}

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

  defp handle_event("confirm_remove_message", %{"id" => id}, socket),
    do: {:halt, open_dialog(socket, id, &{:remove, &1})}

  defp handle_event("confirm_report_message", %{"id" => id}, socket) do
    form =
      Form.for_create(HuddlMessageReport, :report,
        actor: socket.assigns.current_user,
        as: "report",
        transform_params: fn _form, params, _phase -> Map.put(params, "message_id", id) end
      )

    {:halt, open_dialog(socket, id, &{:report, &1, to_form(form)})}
  end

  defp handle_event("close_message_dialog", _params, socket),
    do: {:halt, assign(socket, :message_dialog, nil)}

  defp handle_event("remove_message", _params, socket) do
    %{message_dialog: dialog, current_user: user, huddl: huddl} = socket.assigns

    socket =
      with {:remove, message} <- dialog,
           {:error, _error} <- Communities.remove_huddl_message(message, actor: user) do
        didnt_work(socket)
      else
        _done -> load_messages(socket, huddl)
      end

    {:halt, assign(socket, :message_dialog, nil)}
  end

  defp handle_event("choose_reason", params, %{assigns: %{message_dialog: dialog}} = socket) do
    {:report, message, form} = dialog
    form = Form.validate(form, params["report"] || %{})
    {:halt, assign(socket, :message_dialog, {:report, message, form})}
  end

  defp handle_event("report_message", params, %{assigns: %{message_dialog: dialog}} = socket) do
    {:report, message, form} = dialog

    # Sending without a choice carries no reason; naming it shows what's missing.
    params = Map.put_new(params["report"] || %{}, "reason", "")

    case Form.submit(form, params: params) do
      {:ok, _report} ->
        {:halt,
         socket
         |> assign(:message_dialog, nil)
         |> put_flash(:info, ReportAccount.thanks())
         |> load_messages(socket.assigns.huddl)}

      {:error, form} ->
        if Keyword.has_key?(Form.errors(form), :reason),
          do: {:halt, assign(socket, :message_dialog, {:report, message, form})},
          else: {:halt, socket |> assign(:message_dialog, nil) |> didnt_work()}
    end
  end

  defp handle_event(_event, _params, socket), do: {:cont, socket}

  defp open_dialog(socket, id, dialog) do
    message = Enum.find(socket.assigns.messages, &(&1.id == id))
    socket |> clear_flash() |> assign(:message_dialog, message && dialog.(message))
  end

  defp didnt_work(socket), do: put_flash(socket, :error, "That didn't work. Please try again.")

  defp handle_async(:send_message, result, socket),
    do: {:halt, socket |> assign(:sending_message?, false) |> answer(result)}

  defp handle_async(_name, _result, socket), do: {:cont, socket}

  # The page reloads the chat when it hears that a message was sent.
  defp answer(%{assigns: %{huddl: huddl, current_user: user}} = socket, {:ok, {:ok, _message}}),
    do: assign(socket, :message_form, new_form(huddl, user))

  # It may be because their chat was paused meanwhile, which takes the box away.
  defp answer(socket, result) do
    socket
    |> not_written(result, :message_form, @return_focus)
    |> assign_chat(socket.assigns.huddl)
  end

  # ── the chat ────────────────────────────────────────────────────────

  attr :huddl, :map, required: true
  attr :messages, :list, required: true
  attr :earlier?, :boolean, required: true
  attr :form, :any, required: true, doc: "nil for someone who can't write here"
  attr :sending?, :boolean, required: true
  attr :paused?, :boolean, required: true, doc: "whether the viewer's own chat is paused"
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
      :if={@form || @paused? || @messages != []}
      id="huddl-chat"
      class="huddl-chat"
      aria-labelledby="huddl-chat-title"
      phx-hook="ChatReading"
    >
      <div class="updates-head">
        <h2 id="huddl-chat-title">Chat</h2>
      </div>
      <p :if={@form} class="updates-quiet">
        Anyone signed in who can open this huddl can read and write here.
      </p>
      <%!-- News of the chat leads here, past the notice at the top of the page. --%>
      <p :if={@paused?} class="updates-quiet">
        You can't write here while <a href="#chat-paused" class="underline">your chat is paused</a>.
      </p>

      <.button :if={@earlier?} id="show-earlier-messages" phx-click="show_earlier_messages">
        Show earlier messages
      </.button>
      <ol :if={@messages != []} class="messages" data-live-list>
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

  @doc "Tells someone their chat is paused, where they see it before anything else."
  def chat_paused(assigns) do
    ~H"""
    <div id="chat-paused" class="page-reminder" role="status">
      <.icon name="hero-pause-circle" class="size-5 reminder-icon" />
      <p class="reminder-copy">
        <strong>Your chat is paused while huddlz staff take a look.</strong>
        Until they've decided, nobody sees your chat messages and you can't write new ones.
        If you think this is a mistake, <.link navigate={~p"/help"} class="underline">contact us</.link>.
      </p>
    </div>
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
        <.pill :if={@message.by_organizer} variant={:sun}>Organizer</.pill>
        <.pill :for={reason <- Reason.values()} :if={reason in @message.reported_as} variant={:warn}>
          Reported: {Reason.label(reason)}
        </.pill>
        <time datetime={DateTime.to_iso8601(@message.sent_at)}>{sent_at(@message, @huddl)}</time>
      </header>
      <p class="update-words">{@message.body}</p>
      <p :if={@message.reported_as != []} class="updates-quiet">
        Remove it if it doesn't belong here. If it's fine, leave it.
        <span :if={Enum.any?(@message.reported_as, &Reason.for_staff?/1)}>
          huddlz staff have this report too.
        </span>
      </p>
    </div>
    <.message_action
      :if={Group.active?(@huddl.group)}
      message={@message}
      huddl={@huddl}
      current_user={@current_user}
    />
    """
  end

  # Writers take back their own, organizers remove any or report whoever wrote it to
  # huddlz staff, and anyone else reports the message.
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
    assigns = assign(assigns, :menu, "message-menu-#{assigns.message.id}")

    ~H"""
    <.row_menu id={@menu} name={"#{@message.author.display_name}'s message: #{@message.body}"}>
      <.row_menu_item
        menu={@menu}
        icon="hero-trash"
        phx-click={JS.push_focus(to: "##{@menu}-trigger") |> JS.push("confirm_remove_message")}
        phx-value-id={@message.id}
      >
        Remove message
      </.row_menu_item>
      <ReportAccount.report_menu_item
        :if={ReportAccount.offer?(@current_user, @message.author_id, false)}
        menu={@menu}
        user_id={@message.author_id}
        source={{:huddl, @huddl.id}}
        label="Report to huddlz"
        details={HuddlMessage.quote_for_staff(@message)}
      />
    </.row_menu>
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

  def chat_dialog(%{dialog: {:report, message, form}} = assigns) do
    assigns = assign(assigns, message: message, form: form)

    ~H"""
    <.modal id="message-dialog" show on_cancel={JS.push("close_message_dialog")}>
      <ReportAccount.report_head dialog="message-dialog" title="Report this message?">
        <p class="line-clamp-2">“{@message.body}”</p>
      </ReportAccount.report_head>
      <p class="updates-quiet mt-4">{who_looks(@message)}</p>
      <.form
        for={@form}
        id="report-message-form"
        phx-change="choose_reason"
        phx-submit="report_message"
        class="mt-4"
      >
        <ReportAccount.reasons field={@form[:reason]} />
        <div class="delete-confirm-actions">
          <.button phx-click="close_message_dialog">Cancel</.button>
          <.button type="submit" variant={:primary} phx-disable-with="Sending…">Send report</.button>
        </div>
      </.form>
    </.modal>
    """
  end

  def chat_dialog(%{dialog: {:remove, message}, current_user: user} = assigns) do
    {title, confirm} =
      if message.author_id == user.id,
        do: {"Delete your message?", "Delete message"},
        else: {"Remove this message?", "Remove message"}

    assigns = assign(assigns, message: message, title: title, confirm: confirm)

    ~H"""
    <.confirm_dialog
      id="message-dialog"
      title={@title}
      on_cancel="close_message_dialog"
      cancel_id="close-message-dialog"
      cancel_label="Cancel"
      confirm_id="confirm-message-dialog"
      confirm_label={@confirm}
      phx-click="remove_message"
      phx-disable-with="One moment…"
    >
      <p class="mb-2 line-clamp-2">“{@message.body}”</p>
      <p>It's gone for everyone, and can't be brought back.</p>
    </.confirm_dialog>
    """
  end

  defp who_looks(%{by_organizer: true}),
    do:
      "An organizer wrote this, so only huddlz staff will look at it. They can see that it was you. The message is then hidden for you."

  defp who_looks(_message),
    do:
      "The group's organizers will look at it. We don't tell them who reported it. Threats and scams go to huddlz staff too, who can see that it was you. The message is then hidden for you."
end
