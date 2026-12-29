defmodule HuddlzWeb.Prototype.ConversationLive do
  @moduledoc """
  PROTOTYPE. Everything people can say to each other on one huddl's page:
  updates, notes, private questions and, last, a chat between people going.
  Rendered inside the huddl page, so that page changes by one line.
  """
  use HuddlzWeb, :live_view

  import HuddlzWeb.Prototype.Parts

  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Prototype.Messaging

  @impl true
  def mount(_params, %{"huddl_id" => huddl_id} = session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Huddlz.PubSub, Messaging.topic())
      Phoenix.PubSub.subscribe(Huddlz.PubSub, "huddl:#{huddl_id}")
    end

    viewer =
      session["user_id"] &&
        Ash.get!(User, session["user_id"],
          authorize?: false,
          load: [:current_profile_picture_url]
        )

    {:ok,
     socket
     |> assign(:viewer, viewer)
     |> assign(:huddl_id, huddl_id)
     |> assign(:drafts, %{})
     |> assign(:revision, 0)
     |> assign(:composing, false)
     |> assign(:noting, false)
     |> assign(:removing, nil)
     |> load_huddl()
     |> load_messages(), layout: false}
  end

  @impl true
  def handle_info(:messages_changed, socket), do: {:noreply, load_messages(socket)}

  def handle_info({event, _id}, socket) when event in [:huddl_changed, :huddl_ended],
    do: {:noreply, socket |> load_huddl() |> load_messages()}

  @impl true
  def handle_event("draft", %{"key" => key, "text" => text}, socket),
    do: {:noreply, assign(socket, :drafts, Map.put(socket.assigns.drafts, key, text))}

  def handle_event("write", %{"key" => key, "text" => text} = params, socket) do
    if String.trim(text) != "" and may_write?(key, socket.assigns) do
      write(key, String.trim(text), params, socket.assigns)
      {:noreply, socket |> close_composer(key) |> clear(key)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("compose", _params, socket), do: {:noreply, assign(socket, :composing, true)}
  def handle_event("add_note", _params, socket), do: {:noreply, assign(socket, :noting, true)}

  def handle_event("cancel_compose", _params, socket),
    do: {:noreply, assign(socket, composing: false, noting: false)}

  # Puts the words back in the box they came from.
  def handle_event("reword", %{"id" => id}, socket) do
    post = Messaging.post(socket.assigns.state, id)
    key = if post.space == :answer, do: "answer:#{post.parent}", else: to_string(post.space)
    Messaging.choose(id, :drop)

    {:noreply,
     socket
     |> assign(:drafts, Map.put(socket.assigns.drafts, key, post.text))
     |> assign(:revision, socket.assigns.revision + 1)
     |> assign(:composing, post.space == :update or socket.assigns.composing)
     |> assign(:noting, post.space == :note or socket.assigns.noting)}
  end

  def handle_event("choose", %{"id" => id, "pick" => pick}, socket)
      when pick in ~w(send_anyway try_again ask_us drop) do
    Messaging.choose(id, String.to_existing_atom(pick))
    {:noreply, socket}
  end

  def handle_event("report", %{"id" => id}, socket) do
    Messaging.report(id, socket.assigns.viewer)
    {:noreply, socket}
  end

  def handle_event("undo_report", %{"id" => id}, socket) do
    Messaging.take_back_report(id, socket.assigns.viewer)
    {:noreply, socket}
  end

  def handle_event("block", %{"person" => person}, socket) do
    Messaging.block(socket.assigns.viewer, person)
    {:noreply, socket}
  end

  def handle_event("unblock", %{"person" => person}, socket) do
    Messaging.unblock(socket.assigns.viewer, person)
    {:noreply, socket}
  end

  def handle_event(event, params, %{assigns: %{organizer?: true}} = socket),
    do: {:noreply, organize(event, params, socket)}

  defp organize("hide", %{"id" => id}, socket) do
    Messaging.hide(id)
    socket
  end

  defp organize("unhide", %{"id" => id}, socket) do
    Messaging.unhide(id)
    socket
  end

  defp organize("dismiss_reports", %{"id" => id}, socket) do
    Messaging.dismiss_reports(id)
    socket
  end

  defp organize("ask_remove", %{"id" => id}, socket), do: assign(socket, :removing, id)
  defp organize("cancel_remove", _params, socket), do: assign(socket, :removing, nil)

  defp organize("remove", %{"id" => id}, socket) do
    post = Messaging.post(socket.assigns.state, id)
    Messaging.hide(id)
    Messaging.keep_out(socket.assigns.huddl, post.author, socket.assigns.viewer)
    assign(socket, :removing, nil)
  end

  defp organize("let_back_in", %{"person" => person}, socket) do
    Messaging.let_back_in(socket.assigns.huddl.group_id, person)
    socket
  end

  # ── What this person may do ─────────────────────────────────────────

  defp may_write?(key, %{organizer?: true, viewer: %User{}}) when key in ~w(update note), do: true
  defp may_write?("answer:" <> _question, %{organizer?: true}), do: true
  defp may_write?("chat", %{spot: :going, kept_out?: false}), do: true

  defp may_write?("question", %{viewer: %User{}, organizer?: false, kept_out?: false}),
    do: true

  defp may_write?(_key, _assigns), do: false

  defp write("answer:" <> question, text, params, assigns) do
    Messaging.write(assigns.huddl, :answer, assigns.viewer, text,
      organizer?: true,
      parent: question,
      note: params["note"] == "true" && String.trim(params["question"] || "")
    )
  end

  defp write(key, text, _params, assigns) do
    Messaging.write(assigns.huddl, String.to_existing_atom(key), assigns.viewer, text,
      organizer?: assigns.organizer?
    )
  end

  defp close_composer(socket, "update"), do: assign(socket, :composing, false)
  defp close_composer(socket, "note"), do: assign(socket, :noting, false)
  defp close_composer(socket, _key), do: socket

  defp clear(socket, key) do
    assign(socket,
      drafts: Map.delete(socket.assigns.drafts, key),
      revision: socket.assigns.revision + 1
    )
  end

  # ── Loading ─────────────────────────────────────────────────────────

  defp load_huddl(%{assigns: %{viewer: viewer, huddl_id: id}} = socket) do
    huddl =
      Communities.get_huddl!(id,
        actor: viewer,
        load: [:rsvp_count, :waitlist_count, :viewer_organizes_group, :group]
      )

    spot =
      with %User{} <- viewer,
           {:ok, [%{waitlisted_at: waitlisted_at} | _]} <-
             Communities.check_user_rsvp(id, actor: viewer) do
        if waitlisted_at, do: :waiting, else: :going
      else
        _ -> :none
      end

    socket
    |> assign(:huddl, huddl)
    |> assign(:spot, spot)
    |> assign(:organizer?, viewer != nil and huddl.viewer_organizes_group)
  end

  defp load_messages(%{assigns: %{huddl: huddl, viewer: viewer} = assigns} = socket) do
    state = Messaging.state()
    here = Enum.filter(state.posts, &(&1.huddl.id == huddl.id))
    of = fn space -> Enum.filter(here, &(&1.space == space and visible?(&1, viewer))) end

    questions =
      Enum.filter(of.(:question), &(assigns.organizer? or &1.author.id == viewer.id))

    answers = Enum.group_by(of.(:answer), & &1.parent)

    reported =
      for post <- here,
          post.space == :chat,
          not post.organizer?,
          not post.hidden?,
          count = Enum.count(state.reports, &(&1.post_id == post.id)),
          count > 0,
          do: {post, count}

    kept_out = for {group_id, person} <- state.kept_out, group_id == huddl.group_id, do: person

    assign(socket,
      state: state,
      updates: of.(:update) |> Enum.reverse(),
      notes: of.(:note),
      questions: questions,
      answers: answers,
      chat: of.(:chat),
      reported: reported,
      kept_out: people(kept_out),
      kept_out?: viewer != nil and Messaging.kept_out?(state, huddl.group_id, viewer.id)
    )
  end

  defp visible?(%{status: :sent}, _viewer), do: true
  defp visible?(%{author: %{id: id}}, %{id: id}), do: true
  defp visible?(_post, _viewer), do: false

  defp people([]), do: []

  defp people(ids) do
    require Ash.Query
    User |> Ash.Query.filter(id in ^ids) |> Ash.read!(authorize?: false)
  end

  defp waiting_questions(questions, answers),
    do: Enum.reject(questions, &Enum.any?(answers[&1.id] || [], fn a -> a.status == :sent end))

  # ── Rendering ───────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <div id="prototype-conversation">
      <section :if={@reported != [] and @organizer?} class="convo" aria-labelledby="convo-reported">
        <div class="photo-heading">
          <h2 id="convo-reported">Someone reported this</h2>
          <p>It's hidden for whoever reported it. You decide for everyone else.</p>
        </div>
        <div :for={{post, count} <- @reported} class="panel convo-panel">
          <.message post={post} />
          <p class="convo-quiet">
            Reported by {count} {if count == 1, do: "person", else: "people"}. {post.author.display_name} isn't told.
          </p>
          <.remove_question :if={@removing == post.id} post={post} />
          <div :if={@removing != post.id} class="convo-buttons">
            <.button variant={:primary} phx-click="hide" phx-value-id={post.id}>
              Hide for everyone
            </.button>
            <.button variant={:secondary} phx-click="dismiss_reports" phx-value-id={post.id}>
              Keep it
            </.button>
            <.button variant={:secondary} phx-click="ask_remove" phx-value-id={post.id}>
              Remove and keep out
            </.button>
          </div>
        </div>
      </section>

      <.updates {assigns} />
      <.good_to_know {assigns} />
      <.questions_to_answer :if={@organizer?} {assigns} />
      <.ask :if={not @organizer?} {assigns} />
      <.chat {assigns} />

      <p :for={person <- @kept_out} :if={@organizer?} class="convo-quiet convo-kept-out">
        {person.display_name} is kept out of this group.
        <button type="button" class="link-btn" phx-click="let_back_in" phx-value-person={person.id}>
          Let them back in
        </button>
      </p>
    </div>
    """
  end

  defp updates(assigns) do
    assigns = assign(assigns, :sent, Enum.count(assigns.updates, &(&1.status == :sent)))

    ~H"""
    <section class="convo" aria-labelledby="convo-updates">
      <div class="convo-head">
        <h2 id="convo-updates">Updates</h2>
        <.button :if={@organizer? and not @composing} variant={:primary} phx-click="compose">
          <.icon name="hero-megaphone" class="size-4" /> Send an update
        </.button>
      </div>

      <div :if={@composing} class="panel convo-panel">
        <.composer
          key="update"
          label="Your update"
          placeholder="What do people need to know?"
          send={"Send to #{people_count(@huddl.rsvp_count - 1)}"}
          drafts={@drafts}
          revision={@revision}
          cancel
        >
          <ul class="convo-reach">
            <li>
              <.icon name="hero-user-group" class="size-4" />
              <span><b>{people_count(@huddl.rsvp_count - 1)} with a spot</b> get this</span>
            </li>
            <li>
              <.icon name="hero-bell" class="size-4" />
              <span>On their phone and by email, right away</span>
            </li>
            <li class="is-off">
              <.icon name="hero-clock" class="size-4" />
              <span>The waitlist doesn't get it</span>
            </li>
          </ul>
        </.composer>
      </div>

      <%= if @organizer? or @spot == :going do %>
        <div :for={post <- @updates} class="convo-pin">
          <.icon name="hero-megaphone" class="size-5 convo-pin-icon" />
          <.message post={post} plain stuck={Messaging.stuck?(@state, post)} viewer={@viewer} />
        </div>
        <p :if={@updates == []} class="convo-quiet">Nothing yet.</p>
      <% else %>
        <div :if={@sent > 0} class="panel convo-panel">
          <p class="convo-strong">
            {@sent} {if @sent == 1, do: "update", else: "updates"} for people {if @spot == :waiting,
              do: "with a spot",
              else: "going"}
          </p>
          <p class="convo-quiet">
            {if @spot == :waiting,
              do: "You'll see them here if a spot opens up for you.",
              else: "RSVP to read them."}
          </p>
        </div>
      <% end %>
    </section>
    """
  end

  defp good_to_know(assigns) do
    ~H"""
    <section :if={@notes != [] or @organizer?} class="convo" aria-labelledby="convo-notes">
      <div class="convo-head">
        <div class="photo-heading">
          <h2 id="convo-notes">Good to know</h2>
          <p>Notes from the organizers. Anyone can read these.</p>
        </div>
        <.button :if={@organizer? and not @noting} variant={:secondary} phx-click="add_note">
          Add a note
        </.button>
      </div>
      <div :if={@noting} class="panel convo-panel">
        <.composer
          key="note"
          label="Your note"
          placeholder="There are bike racks by the side door."
          send="Add note"
          drafts={@drafts}
          revision={@revision}
          cancel
        />
      </div>
      <div :for={post <- @notes} class="convo-line">
        <p :if={post.note not in [nil, ""]} class="convo-asked">{post.note}</p>
        <p class="convo-text">{post.text}</p>
        <.outcome post={post} viewer={@viewer} stuck={Messaging.stuck?(@state, post)} />
      </div>
    </section>
    """
  end

  defp questions_to_answer(assigns) do
    assigns = assign(assigns, :waiting, waiting_questions(assigns.questions, assigns.answers))

    ~H"""
    <section class="convo" aria-labelledby="convo-questions">
      <div class="photo-heading">
        <h2 id="convo-questions">Questions</h2>
        <p>
          {if @waiting == [],
            do: "Nobody is waiting for an answer.",
            else:
              "#{length(@waiting)} waiting for an answer. Only the person asking and the organizers can read these."}
        </p>
      </div>
      <div :for={question <- @questions} class="convo-thread">
        <.message post={question} />
        <div :for={answer <- @answers[question.id] || []} class="convo-answer">
          <.message
            post={answer}
            viewer={@viewer}
            stuck={Messaging.stuck?(@state, answer)}
          />
        </div>
        <div :if={question in @waiting and (@answers[question.id] || []) == []} class="convo-answer">
          <.composer
            key={"answer:#{question.id}"}
            label={"Answer #{question.author.display_name}"}
            placeholder="Your answer"
            send="Answer"
            drafts={@drafts}
            revision={@revision}
          >
            <label class="convo-check">
              <input type="hidden" name="note" value="false" />
              <input type="checkbox" class="checkbox-cyber" name="note" value="true" />
              <span>Also add it to Good to know, without {question.author.display_name}'s name</span>
            </label>
            <label class="convo-reworded">
              <span>The question as everyone will read it. Take out anything personal.</span>
              <input type="text" name="question" value={question.text} maxlength="200" />
            </label>
          </.composer>
        </div>
      </div>
    </section>
    """
  end

  defp ask(assigns) do
    ~H"""
    <section class="convo" aria-labelledby="convo-ask">
      <div class="photo-heading">
        <h2 id="convo-ask">Ask the organizers</h2>
        <p>Only you and the organizers can read this.</p>
      </div>
      <div :for={question <- @questions} class="convo-thread">
        <.message post={question} viewer={@viewer} stuck={Messaging.stuck?(@state, question)} />
        <div :for={answer <- @answers[question.id] || []} class="convo-answer">
          <.message post={answer} />
        </div>
        <p
          :if={question.status == :sent and (@answers[question.id] || []) == []}
          class="convo-quiet convo-answer"
          role="status"
        >
          Sent. We'll tell you when an organizer answers.
        </p>
      </div>
      <%= cond do %>
        <% @viewer == nil -> %>
          <p class="convo-quiet">Sign in to ask a question.</p>
        <% @kept_out? -> %>
          <p class="convo-quiet">The organizers have kept you out of this group.</p>
        <% true -> %>
          <.composer
            key="question"
            label="Your question"
            hide_label
            placeholder="Is there somewhere to lock a bike?"
            send="Ask"
            drafts={@drafts}
            revision={@revision}
          />
      <% end %>
    </section>
    """
  end

  defp chat(assigns) do
    ~H"""
    <section class="convo" aria-labelledby="convo-chat">
      <div class="photo-heading">
        <h2 id="convo-chat">Chat</h2>
        <p :if={@spot == :going}>
          Between the {people_count(@huddl.rsvp_count)} going. No emails; look in when you like.
        </p>
        <p :if={@spot == :waiting}>For people with a spot. It opens for you if you get one.</p>
        <p :if={@spot == :none}>For people going. RSVP to join in.</p>
      </div>
      <%= if @spot == :going do %>
        <.chat_message
          :for={post <- @chat}
          :if={not MapSet.member?(@state.blocks, {@viewer.id, post.author.id})}
          post={post}
          viewer={@viewer}
          organizer?={@organizer?}
          state={@state}
          removing={
            if @removing not in Enum.map(@reported, fn {post, _} -> post.id end), do: @removing
          }
        />
        <p :for={person <- blocked_here(@chat, @state, @viewer)} class="convo-quiet">
          You blocked {person.display_name}. You won't see their messages.
          <button type="button" class="link-btn" phx-click="unblock" phx-value-person={person.id}>
            Undo
          </button>
        </p>
        <.composer
          key="chat"
          label="Your message"
          hide_label
          placeholder="Say something to everyone going"
          send="Send"
          drafts={@drafts}
          revision={@revision}
        />
      <% end %>
    </section>
    """
  end

  defp blocked_here(chat, state, viewer) do
    chat
    |> Enum.map(& &1.author)
    |> Enum.uniq_by(& &1.id)
    |> Enum.filter(&MapSet.member?(state.blocks, {viewer.id, &1.id}))
  end

  defp chat_message(assigns) do
    reported? =
      Enum.any?(
        assigns.state.reports,
        &(&1.post_id == assigns.post.id and &1.by == assigns.viewer.id)
      )

    assigns =
      assign(assigns,
        reported?: reported?,
        mine?: assigns.post.author.id == assigns.viewer.id,
        menu: "menu-#{assigns.post.id}"
      )

    ~H"""
    <%= cond do %>
      <% @post.hidden? -> %>
        <p class="convo-quiet convo-gone">
          An organizer hid a message.
          <button
            :if={@organizer?}
            type="button"
            class="link-btn"
            phx-click="unhide"
            phx-value-id={@post.id}
          >
            Show it again
          </button>
        </p>
      <% @reported? -> %>
        <p class="convo-quiet convo-gone" role="status">
          Hidden for you. {if @post.organizer?, do: "huddlz staff", else: "The organizers"} will look at it.
          <button type="button" class="link-btn" phx-click="undo_report" phx-value-id={@post.id}>
            Undo
          </button>
        </p>
      <% true -> %>
        <.message post={@post} viewer={@viewer} stuck={Messaging.stuck?(@state, @post)}>
          <:menu :if={not @mine? and not (@organizer? and @post.organizer?)}>
            <.row_menu id={@menu} name={"the message from #{@post.author.display_name}"}>
              <%= if @organizer? do %>
                <.row_menu_item
                  menu={@menu}
                  icon="hero-eye-slash"
                  phx-click="hide"
                  phx-value-id={@post.id}
                >
                  Hide for everyone
                </.row_menu_item>
                <.row_menu_item
                  menu={@menu}
                  icon="hero-no-symbol"
                  danger
                  phx-click="ask_remove"
                  phx-value-id={@post.id}
                >
                  Remove and keep out
                </.row_menu_item>
              <% else %>
                <.row_menu_item
                  menu={@menu}
                  icon="hero-flag"
                  phx-click="report"
                  phx-value-id={@post.id}
                >
                  Report and hide
                </.row_menu_item>
                <.row_menu_item
                  menu={@menu}
                  icon="hero-no-symbol"
                  phx-click="block"
                  phx-value-person={@post.author.id}
                >
                  Block {@post.author.display_name}
                </.row_menu_item>
              <% end %>
            </.row_menu>
          </:menu>
          <.remove_question :if={@removing == @post.id} post={@post} />
        </.message>
    <% end %>
    """
  end

  defp remove_question(assigns) do
    ~H"""
    <div class="convo-held" role="alert">
      <p>
        <strong>Remove {@post.author.display_name} and keep them out?</strong>
        They lose their spot here and leave the group. They can't join or RSVP again unless you let them back in.
      </p>
      <div class="convo-buttons">
        <.button variant={:destructive} phx-click="remove" phx-value-id={@post.id}>
          Remove and keep out
        </.button>
        <.button variant={:secondary} phx-click="cancel_remove">Cancel</.button>
      </div>
    </div>
    """
  end
end
