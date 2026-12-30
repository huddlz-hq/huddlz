defmodule HuddlzWeb.HuddlLive.Updates do
  @moduledoc """
  The Updates section of a huddl's page: organizers write there, people going read
  there, and everyone else sees how many there are.

  The page mounts this module to answer the section's events, calls
  `assign_updates/2` whenever it loads the huddl, and renders `<.updates>` where the
  section goes and `<.update_dialogs>` once.

  Reading someone's words takes seconds, so sending runs beside the page. Until it's
  done the words stay in the box, whatever comes back. Closing the page doesn't stop it.
  """
  use HuddlzWeb, :html

  import HuddlzWeb.Components.RulesCheckAgreement
  import Phoenix.LiveView

  alias Huddlz.Accounts
  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.{Group, HuddlUpdate}
  alias Huddlz.RulesCheck
  alias Huddlz.RulesCheck.NotSent
  alias Huddlz.SeeThrough
  alias HuddlzWeb.AuthReturnTo
  alias Phoenix.LiveView.JS

  @longest 2000

  # `:reach` is how many people an update goes to. `:box` numbers the text box: a new
  # one is empty, whatever the browser remembers. `:key` tells this box from every other
  # one there has been, and the browser holds on to it; see `submission/1`. `:start?` puts
  # the cursor in the box, for someone who has just agreed.
  @writer %{
    can?: false,
    agreed?: false,
    reach: 0,
    start?: false,
    words: "",
    box: 0,
    key: "",
    checking?: false,
    answer: nil
  }

  @doc "The events that write, which a page asks people to confirm their address for."
  def writing_events,
    do: ~w(write_update agree_to_check send_update send_update_as_is remove_update)

  def on_mount(:default, _params, _session, socket) do
    {:cont,
     socket
     |> assign(updates: [], update_writer: %{@writer | key: new_key()}, update_dialog: nil)
     |> attach_hook(:updates, :handle_event, &handle_event/3)
     |> attach_hook(:updates, :handle_async, &handle_async/3)}
  end

  @doc "Loads what the viewer may see and do. What they've written so far is left alone."
  def assign_updates(socket, huddl) do
    user = socket.assigns.current_user

    updates =
      if huddl.update_count > 0 and huddl.updates_visible,
        do: Communities.list_huddl_updates!(huddl.id, actor: user, load: [:author_name]),
        else: []

    can? = can_write?(huddl, user)

    socket
    |> assign(:updates, updates)
    |> write(
      can?: can?,
      agreed?: User.agreed_to_rules_check?(user),
      reach: if(can?, do: HuddlUpdate.reach(huddl.id, user.id), else: 0)
    )
    |> put_away_if_sent()
  end

  defp can_write?(_huddl, nil), do: false

  defp can_write?(huddl, user) do
    huddl.takes_updates and Group.active?(huddl.group) and RulesCheck.configured?() and
      Communities.can_send_huddl_update?(user, huddl.id, "")
  end

  # The words in the box can go out without it, once the page has lost its connection.
  # Then they aren't there to send again, even if the update has been removed since.
  defp put_away_if_sent(%{assigns: %{update_writer: writer}} = socket) do
    if not writer.checking? and String.trim(writer.words) != "" and
         HuddlUpdate.sent?(submission(writer)),
       do: sent(socket, nil),
       else: socket
  end

  # The id an update gets when it's sent with these words from this box. A page that
  # comes back to them can tell whether they went out, and can't send them twice.
  defp submission(%{key: key, words: words}) do
    <<id::binary-16, _rest::binary>> = :crypto.hash(:sha256, [key, String.trim(words)])
    Ecto.UUID.load!(id)
  end

  defp new_key, do: Ecto.UUID.generate()

  defp write(socket, changes), do: update(socket, :update_writer, &Enum.into(changes, &1))

  # ── events ──────────────────────────────────────────────────────────

  defp handle_event("write_update", _params, socket),
    do: {:halt, assign(socket, :update_dialog, :agree)}

  defp handle_event("close_update_dialog", _params, socket),
    do: {:halt, assign(socket, :update_dialog, nil)}

  defp handle_event("agree_to_check", _params, socket) do
    case Accounts.agree_to_rules_check(socket.assigns.current_user,
           actor: socket.assigns.current_user
         ) do
      {:ok, %{rules_check_agreed_at: agreed_at}} ->
        {:halt,
         socket
         |> update(:current_user, &%{&1 | rules_check_agreed_at: agreed_at})
         |> assign(:update_dialog, nil)
         |> write(agreed?: true, start?: true, answer: nil)}

      {:error, _error} ->
        {:halt, put_flash(socket, :error, "Couldn't save that. Please try again.")}
    end
  end

  defp handle_event("draft_update", %{"update" => %{"words" => words}}, socket),
    do: {:halt, draft(socket, words)}

  # What the browser still had when the page lost its connection.
  defp handle_event("recover_update", %{"update" => %{"words" => words, "key" => key}}, socket),
    do: {:halt, socket |> write(words: words, key: key) |> put_away_if_sent()}

  defp handle_event("send_update", %{"update" => %{"words" => words}}, socket),
    do: {:halt, socket |> draft(words) |> send_words(false)}

  # Only words that were asked about go as they are. They can have changed since the
  # button was pressed.
  defp handle_event("send_update_as_is", _params, socket),
    do: {:halt, send_words(socket, asked?(socket.assigns.update_writer.answer))}

  defp handle_event("confirm_remove_update", %{"id" => id}, socket) do
    update = Enum.find(socket.assigns.updates, &(&1.id == id))
    {:halt, assign(socket, :update_dialog, update && {:remove, update})}
  end

  defp handle_event("remove_update", _params, socket) do
    socket =
      with {:remove, update} <- socket.assigns.update_dialog,
           :ok <- Communities.remove_huddl_update(update, actor: socket.assigns.current_user) do
        update(socket, :updates, fn updates -> Enum.reject(updates, &(&1.id == update.id)) end)
      else
        _ -> put_flash(socket, :error, "Couldn't remove that update. Please try again.")
      end

    {:halt, assign(socket, :update_dialog, nil)}
  end

  defp handle_event(_event, _params, socket), do: {:cont, socket}

  # An answer is about the words it was given for, so changing them puts it away. The
  # space around them isn't read.
  defp draft(%{assigns: %{update_writer: writer}} = socket, words) do
    same? = String.trim(words) == String.trim(writer.words)
    write(socket, words: words, answer: if(same?, do: writer.answer))
  end

  defp send_words(%{assigns: %{update_writer: %{checking?: true}}} = socket, _as_is?), do: socket

  # The same words would only be read again.
  defp send_words(
         %{assigns: %{update_writer: %{answer: %NotSent{reason: :blocked}}}} = socket,
         _as_is?
       ),
       do: socket

  defp send_words(%{assigns: assigns} = socket, as_is?) do
    %{huddl: huddl, current_user: user, update_writer: %{words: words} = writer} = assigns
    input = %{send_as_is: as_is?}
    opts = [actor: user, private_arguments: %{submission: submission(writer)}]
    send = fn -> Communities.send_huddl_update(huddl.id, words, input, opts) end

    if String.trim(words) == "",
      do: write(socket, answer: "Write something first."),
      else:
        socket
        |> write(checking?: true, answer: nil)
        |> start_async(:send_update, fn -> SeeThrough.run(send) end)
  end

  defp handle_async(:send_update, result, socket),
    do: {:halt, socket |> write(checking?: false) |> answer(result)}

  defp handle_async(_name, _result, socket), do: {:cont, socket}

  # The page reloads its updates when it hears that one was sent.
  defp answer(socket, {:ok, {:ok, update}}),
    do: sent(socket, Ash.Resource.get_metadata(update, :sent_to))

  defp answer(socket, {:ok, {:error, error}}) do
    case problem(error) do
      %NotSent{reason: :not_agreed} ->
        socket |> write(agreed?: false) |> assign(:update_dialog, :agree)

      %NotSent{reason: :being_checked} = problem ->
        socket |> write(answer: problem) |> put_away_if_sent()

      :sent_before ->
        sent(socket, nil)

      problem ->
        write(socket, answer: problem)
    end
  end

  defp answer(socket, {:exit, _reason}), do: write(socket, answer: went_wrong())

  # `sent_to` is how many people it went to, when this page is the one that sent it.
  defp sent(socket, sent_to) do
    write(socket,
      words: "",
      box: socket.assigns.update_writer.box + 1,
      key: new_key(),
      start?: false,
      answer: {:sent, sent_to}
    )
  end

  defp problem(%{errors: errors}) when is_list(errors),
    do: Enum.find_value(errors, went_wrong(), &known_problem/1)

  defp problem(_error), do: went_wrong()

  defp known_problem(%NotSent{} = error), do: error
  defp known_problem(%{field: :id}), do: :sent_before
  defp known_problem(%{field: :body}), do: "Keep it under 2,000 characters."

  defp known_problem(%{field: field, message: message}) when field in [:huddl_id, :base],
    do: message

  defp known_problem(_error), do: nil

  defp went_wrong, do: "Something went wrong and it wasn't sent. Please try again."

  # ── the section ─────────────────────────────────────────────────────

  attr :huddl, :map, required: true
  attr :updates, :list, required: true
  attr :writer, :map, required: true
  attr :attendance, :atom, required: true
  attr :current_user, :map, required: true
  attr :return_to, :string, required: true

  def updates(assigns) do
    ~H"""
    <section
      :if={@writer.can? or @huddl.update_count > 0}
      id="huddl-updates"
      class="huddl-updates"
      aria-labelledby="huddl-updates-title"
    >
      <div class="updates-head">
        <h2 id="huddl-updates-title">Updates</h2>
        <.button
          :if={@writer.can? and not @writer.agreed?}
          id="write-update"
          variant={:primary}
          phx-click={JS.push_focus() |> JS.push("write_update")}
        >
          <.icon name="hero-megaphone" class="size-4" /> Write an update
        </.button>
      </div>

      <.composer
        :if={@writer.can? and @writer.agreed?}
        writer={@writer}
        huddl={@huddl}
      />

      <%= if @huddl.updates_visible do %>
        <p :if={@updates == [] and @writer.can? and not @writer.agreed?} class="updates-quiet">
          Tell the people {going(@huddl)} something they need to know. Only they and the organizers can read it.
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
      <% else %>
        <div class="updates-locked">
          <p>
            <strong>{ngettext(
              "1 update for people %{going}",
              "%{count} updates for people %{going}",
              @huddl.update_count,
              going: going(@huddl)
            )}</strong>
          </p>
          <p class="updates-quiet">
            <.link :if={is_nil(@current_user)} href={AuthReturnTo.path(~p"/sign-in", @return_to)}>Sign in</.link>
            {locked_copy(@huddl, @attendance, @current_user)}
          </p>
        </div>
      <% end %>
    </section>
    """
  end

  defp locked_copy(%{update_count: 1} = huddl, attendance, user),
    do: locked_copy(huddl.status, huddl.at_capacity, attendance, user, "it")

  defp locked_copy(huddl, attendance, user),
    do: locked_copy(huddl.status, huddl.at_capacity, attendance, user, "them")

  defp locked_copy(status, _full?, _attendance, _user, them)
       when status in [:completed, :cancelled],
       do: "Only the organizers and people who RSVPd can read #{them}."

  defp locked_copy(_status, _full?, :waitlisted, _user, them),
    do: "You'll see #{them} here if a spot opens up for you."

  defp locked_copy(_status, _full?, _attendance, nil, them), do: "and RSVP to read #{them}."

  defp locked_copy(_status, true, _attendance, _user, them),
    do: "Only the organizers and people with a spot can read #{them}."

  defp locked_copy(_status, _full?, _attendance, _user, them), do: "RSVP to read #{them}."

  defp sent_at(update, huddl) do
    update.sent_at
    |> DateTime.shift_zone!(huddl.time_zone)
    |> Calendar.strftime("%a, %b %-d · %-I:%M %p")
  end

  # ── writing ─────────────────────────────────────────────────────────

  attr :writer, :map, required: true
  attr :huddl, :map, required: true

  defp composer(assigns) do
    assigns = assign(assigns, longest: @longest, field: "update-words-#{assigns.writer.box}")

    ~H"""
    <form
      id="update-form"
      class="update-form"
      phx-change="draft_update"
      phx-submit="send_update"
      phx-auto-recover="recover_update"
    >
      <input type="hidden" name="update[key]" value={@writer.key} />
      <label class="form-label" for={@field}>Your update</label>
      <textarea
        id={@field}
        name="update[words]"
        class="form-textarea"
        rows="2"
        maxlength={@longest}
        placeholder="What do people need to know?"
        readonly={@writer.checking?}
        phx-debounce="200"
        phx-mounted={@writer.start? && JS.focus()}
      >{Phoenix.HTML.Form.normalize_value("textarea", @writer.words)}</textarea>
      <p class="updates-quiet">{reach_copy(@huddl, @writer.reach)}</p>
      <.answer :if={@writer.answer} answer={@writer.answer} />
      <div class="update-actions">
        <.button
          :if={asked?(@writer.answer)}
          id="send-update-as-is"
          variant={:primary}
          phx-click="send_update_as_is"
        >
          Send it as it is
        </.button>
        <.button
          :if={not asked?(@writer.answer)}
          type="submit"
          id="send-update"
          variant={:primary}
          disabled={@writer.checking?}
        >
          {if @writer.checking?, do: "Checking…", else: send_label(@writer.reach)}
        </.button>
        <span :if={@writer.checking?} class="updates-quiet" role="status">
          An AI is reading it first. This usually takes a few seconds.
        </span>
      </div>
    </form>
    """
  end

  defp asked?(%NotSent{reason: :ask}), do: true
  defp asked?(_answer), do: false

  defp send_label(0), do: "Post update"
  defp send_label(reach), do: "Send to #{people(reach)}"

  defp reach_copy(%{status: :completed}, 0),
    do: "Nobody else RSVPd. Only the organizers will see it."

  defp reach_copy(%{status: :completed} = huddl, reach), do: gets_it(huddl, reach)
  defp reach_copy(_huddl, 0), do: "Nobody else is going yet. Anyone who RSVPs can read it here."
  defp reach_copy(huddl, reach), do: "#{gets_it(huddl, reach)} The waitlist doesn't."

  defp gets_it(huddl, reach) do
    ngettext(
      "1 person %{going} gets it here, and by email or phone if they have those on.",
      "%{count} people %{going} get it here, and by email or phone if they have those on.",
      reach,
      going: going(huddl)
    )
  end

  defp going(%{status: status}) when status in [:completed, :cancelled], do: "who RSVPd"
  defp going(_huddl), do: "going"

  defp people(count), do: ngettext("1 person", "%{count} people", count)

  attr :answer, :any, required: true

  defp answer(%{answer: {:sent, sent_to}} = assigns) do
    assigns = assign(assigns, :copy, sent_copy(sent_to))

    ~H"""
    <p id="update-sent" class="update-sent" role="status">{@copy}</p>
    """
  end

  defp answer(%{answer: %NotSent{reason: :ask}} = assigns) do
    ~H"""
    <div class="update-answer" role="alert">
      <p><strong>Send this as it is?</strong></p>
      <p>
        <%= if @answer.rule do %>
          {what(@answer)} could read as <strong>{@answer.rule}</strong>
          to someone who doesn't know you.
        <% else %>
          Someone who doesn't know you could take this badly.
        <% end %>
        You can change the words above, or send it.
      </p>
    </div>
    """
  end

  defp answer(%{answer: %NotSent{reason: :blocked}} = assigns) do
    ~H"""
    <div class="update-answer" role="alert">
      <p><strong>Not sent.</strong></p>
      <p>
        <%= if @answer.rule do %>
          {what(@answer)} looks like <strong>{@answer.rule}</strong>, which the
          <.link href={~p"/code-of-conduct"}>Code of Conduct</.link> doesn't allow.
        <% else %>
          This may go against the <.link href={~p"/code-of-conduct"}>Code of Conduct</.link>.
        <% end %>
        Change the words and send it again.
      </p>
    </div>
    """
  end

  defp answer(%{answer: %NotSent{reason: :held}} = assigns) do
    ~H"""
    <div class="update-answer" role="alert">
      <p><strong>Not sent.</strong></p>
      <p>
        <%= if @answer.rule do %>
          {what(@answer)} reads as <strong>{@answer.rule}</strong>.
        <% else %>
          This reads as a threat or a risk to a child.
        <% end %>
        huddlz staff will look at it.
      </p>
    </div>
    """
  end

  defp answer(%{answer: %NotSent{}} = assigns) do
    ~H"""
    <div class="update-answer" role="alert">
      <p><strong>Not sent yet.</strong> {NotSent.explain(@answer)}</p>
    </div>
    """
  end

  defp answer(assigns) do
    ~H"""
    <p class="form-error" role="alert">{@answer}</p>
    """
  end

  defp sent_copy(nil), do: "Sent."
  defp sent_copy(0), do: "Posted."
  defp sent_copy(count), do: "Sent to #{people(count)}."

  defp what(%{quote: nil}), do: "This"
  defp what(%{quote: quote}), do: "“#{quote}”"

  # ── dialogs ─────────────────────────────────────────────────────────

  attr :dialog, :any, required: true

  def update_dialogs(%{dialog: :agree} = assigns) do
    ~H"""
    <.modal id="rules-check-dialog" show on_cancel={JS.push("close_update_dialog")}>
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
        People going can't read it here or in their notifications any more. Emails and phone notifications already sent can't be taken back.
      </p>
    </.confirm_dialog>
    """
  end

  def update_dialogs(assigns), do: ~H""
end
