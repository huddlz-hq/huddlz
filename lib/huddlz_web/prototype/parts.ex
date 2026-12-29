defmodule HuddlzWeb.Prototype.Parts do
  @moduledoc "PROTOTYPE. One message, the box you write in, and what the check says."
  use Phoenix.Component
  use HuddlzWeb.Components

  use Phoenix.VerifiedRoutes,
    endpoint: HuddlzWeb.Endpoint,
    router: HuddlzWeb.Router,
    statics: HuddlzWeb.static_paths()

  alias Phoenix.LiveView.JS

  attr :post, :map, required: true
  attr :viewer, :map, default: nil
  attr :stuck, :boolean, default: false
  attr :plain, :boolean, default: false, doc: "without the person's mark"
  slot :menu
  slot :inner_block

  def message(assigns) do
    ~H"""
    <article class={["convo-msg", @plain && "is-plain"]}>
      <.person_mark :if={not @plain} user={@post.author} />
      <div class="convo-msg-body">
        <header>
          <b>{@post.author.display_name}</b>
          <.pill :if={@post.organizer? and not @plain}>Organizer</.pill>
          <small :if={@post.status == :sent}>
            {ago(@post.at)}{if @post.space == :update and @post.reach,
              do: " · sent to #{people_count(@post.reach)}"}
          </small>
        </header>
        <p class="convo-text">{@post.text}</p>
        <.outcome post={@post} viewer={@viewer} stuck={@stuck} />
        {render_slot(@inner_block)}
      </div>
      {render_slot(@menu)}
    </article>
    """
  end

  attr :post, :map, required: true
  attr :viewer, :map, default: nil
  attr :stuck, :boolean, default: false

  @doc "Shown to the writer alone, until the words are out."
  def outcome(%{post: %{status: :sent}} = assigns), do: ~H""

  def outcome(%{post: %{status: :checking}} = assigns) do
    ~H"""
    <p class="convo-quiet" role="status">
      {if @post.second_look?, do: "Taking a second look…", else: "Sending…"}
    </p>
    """
  end

  def outcome(%{post: %{status: :ask}} = assigns) do
    ~H"""
    <div class="convo-held" role="alert">
      <p>
        <strong>Send this as it is?</strong>
        “{@post.quote}” could read as <strong>{@post.rule}</strong>
        to someone who doesn't know you. It's up to you.
      </p>
      <div class="convo-buttons">
        <.pick id={@post.id} pick="send_anyway" variant={:primary}>Send anyway</.pick>
        <.reword id={@post.id} variant={:secondary} />
      </div>
    </div>
    """
  end

  def outcome(%{post: %{status: :blocked}} = assigns) do
    ~H"""
    <div class="convo-held" role="alert">
      <p>
        <strong>Not sent. Only you can see this.</strong>
        <.finding post={@post} /> which the
        <.link href={~p"/code-of-conduct"} class="convo-inline">Code of Conduct</.link>
        doesn't allow. {if @stuck,
          do: "Still stuck? Ask us to look at it.",
          else: "Change the words and send it again."}
      </p>
      <div class="convo-buttons">
        <.reword id={@post.id} variant={:primary} />
        <.pick :if={@stuck} id={@post.id} pick="ask_us" variant={:secondary}>Ask us</.pick>
        <.pick id={@post.id} pick="drop" variant={:muted}>Delete</.pick>
      </div>
    </div>
    """
  end

  def outcome(%{post: %{status: :threat}} = assigns) do
    ~H"""
    <div class="convo-held" role="alert">
      <p>
        <strong>Not sent.</strong>
        “{@post.quote || @post.text}” reads as <strong>{@post.rule}</strong>. huddlz staff will look at it.
      </p>
    </div>
    """
  end

  def outcome(%{post: %{status: :asked}} = assigns) do
    ~H"""
    <div class="convo-held" role="status">
      <p>
        <strong>We'll take a look.</strong> Usually within a week. Nobody else can read it until then.
      </p>
    </div>
    """
  end

  def outcome(%{post: %{status: :waiting}} = assigns) do
    ~H"""
    <div class="convo-held" role="status">
      <p><strong>Not sent yet.</strong> We can't check messages right now.</p>
      <div class="convo-buttons">
        <.pick id={@post.id} pick="try_again" variant={:primary}>Try again</.pick>
        <.pick id={@post.id} pick="drop" variant={:muted}>Delete</.pick>
      </div>
    </div>
    """
  end

  defp finding(assigns) do
    ~H"""
    <%= if @post.quote do %>
      “{@post.quote}” looks like <strong>{@post.rule}</strong>,
    <% else %>
      This looks like <strong>{@post.rule}</strong>,
    <% end %>
    """
  end

  attr :id, :string, required: true
  attr :pick, :string, required: true
  attr :variant, :atom, required: true
  slot :inner_block, required: true

  defp pick(assigns) do
    ~H"""
    <.button variant={@variant} phx-click="choose" phx-value-id={@id} phx-value-pick={@pick}>
      {render_slot(@inner_block)}
    </.button>
    """
  end

  defp reword(assigns) do
    ~H"""
    <.button variant={@variant} phx-click="reword" phx-value-id={@id}>Change the words</.button>
    """
  end

  attr :key, :string, required: true
  attr :label, :string, required: true
  attr :hide_label, :boolean, default: false
  attr :placeholder, :string, required: true
  attr :send, :string, required: true
  attr :drafts, :map, required: true
  attr :revision, :integer, required: true
  attr :cancel, :boolean, default: false
  slot :inner_block

  # A new revision is a new box: that is what empties it after sending, and
  # fills it again when someone wants to change the words.
  def composer(assigns) do
    assigns = assign(assigns, :box, "box-#{assigns.key}-#{assigns.revision}")

    ~H"""
    <form class="convo-composer" phx-submit="write" phx-change="draft" id={"form-#{@box}"}>
      <input type="hidden" name="key" value={@key} />
      <label class={if @hide_label, do: "sr-only", else: "form-label"} for={@box}>{@label}</label>
      <textarea
        id={@box}
        name="text"
        class="form-textarea"
        rows="2"
        placeholder={@placeholder}
        phx-mounted={if @drafts[@key], do: JS.focus()}
      >{@drafts[@key]}</textarea>
      {render_slot(@inner_block)}
      <div class="convo-buttons">
        <.button variant={:primary} type="submit">{@send}</.button>
        <.button :if={@cancel} variant={:muted} type="button" phx-click="cancel_compose">
          Cancel
        </.button>
      </div>
    </form>
    """
  end

  def people_count(1), do: "1 person"
  def people_count(count), do: "#{count} people"

  def ago(at) do
    case DateTime.diff(DateTime.utc_now(), at, :minute) do
      minutes when minutes < 1 -> "Just now"
      minutes when minutes < 60 -> "#{minutes} min ago"
      minutes when minutes < 120 -> "1 hour ago"
      minutes when minutes < 1440 -> "#{div(minutes, 60)} hours ago"
      minutes when minutes < 2880 -> "Yesterday"
      minutes -> "#{div(minutes, 1440)} days ago"
    end
  end
end
