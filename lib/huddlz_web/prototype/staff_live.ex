defmodule HuddlzWeb.Prototype.StaffLive do
  @moduledoc """
  PROTOTYPE. What the rules check leaves for huddlz staff, above the account
  reports on the Reports page: threats right away, everything else once a week.
  """
  use HuddlzWeb, :live_view

  import HuddlzWeb.Prototype.Parts, only: [ago: 1]

  alias Huddlz.Accounts.User
  alias Huddlz.Prototype.Messaging

  @impl true
  def mount(_params, %{"user_id" => user_id}, socket) do
    admin? = User.admin?(Ash.get!(User, user_id, authorize?: false))
    if connected?(socket), do: Phoenix.PubSub.subscribe(Huddlz.PubSub, Messaging.topic())
    {:ok, socket |> assign(admin?: admin?, open: nil) |> load(), layout: false}
  end

  @impl true
  def handle_info(:messages_changed, socket), do: {:noreply, load(socket)}

  @impl true
  def handle_event("open", %{"id" => id}, socket),
    do: {:noreply, assign(socket, :open, if(socket.assigns.open != id, do: id))}

  def handle_event("decide", %{"id" => id, "pick" => pick}, %{assigns: %{admin?: true}} = socket)
      when pick in ~w(keep release remove) do
    Messaging.staff_decide(id, String.to_existing_atom(pick))
    {:noreply, assign(socket, :open, nil)}
  end

  defp load(%{assigns: %{admin?: false}} = socket), do: assign(socket, now: [], weekly: [])

  defp load(socket) do
    {now, weekly} = Enum.split_with(Messaging.state().staff, &(&1.urgency == :now))
    assign(socket, now: now, weekly: weekly)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id="prototype-staff">
      <.section
        title="Right away"
        hint="You got an alert for each of these"
        empty="Nothing that can't wait."
        items={@now}
        open={@open}
      />
      <.section
        title="This week"
        hint="In your Monday email. Nothing breaks if you wait"
        empty="Nobody is stuck."
        items={@weekly}
        open={@open}
      />
    </div>
    """
  end

  defp section(assigns) do
    ~H"""
    <div class="panel roster">
      <section class="role-section">
        <div class="role-section-head">
          <h3>{@title}</h3>
          <span class="muted role-section-hint">{@hint}</span>
        </div>
        <p :if={@items == []} class="muted role-section-empty">{@empty}</p>
        <div class="row-list">
          <div :for={item <- @items} class="row member-row report-row">
            <.person_mark user={item.who} />
            <div class="member-copy">
              <div class="row-title">
                {item.who.display_name}
                <.pill variant={if item.decided, do: :muted, else: :magenta}>
                  {status(item)}
                </.pill>
              </div>
              <div class="meta report-meta">
                <span>{item.place}</span>
                <span :if={item.huddl}>· in {item.huddl.title}</span>
                <span>· {ago(item.at)}</span>
              </div>
              <p class="report-quote">“{item.text}”</p>
            </div>
            <div class="account-row-actions">
              <.button
                :if={is_nil(item.decided)}
                phx-click="open"
                phx-value-id={item.id}
                aria-expanded={@open == item.id}
              >
                Review
              </.button>
            </div>
            <div :if={@open == item.id} class="review-card">
              <div class="review-facts">
                <div>
                  <p class="review-key">What stood out</p>
                  <p class="review-value">
                    {cond do
                      item.reported? -> "A member reported an organizer"
                      item.quote -> "“#{item.quote}”"
                      true -> "No single phrase"
                    end}
                    <small :if={item.rule}>Reads as {item.rule}. Both readers agreed.</small>
                  </p>
                </div>
                <div>
                  <p class="review-key">Account</p>
                  <p class="review-value">
                    {item.who.display_name}
                    <small>
                      <.link
                        navigate={~p"/admin/users?#{[q: to_string(item.who.email)]}"}
                        class="link-btn"
                      >
                        Open in Users
                      </.link>
                      to suspend it
                    </small>
                  </p>
                </div>
              </div>
              <div class="review-foot">
                <p class="muted">
                  {if item.reported?,
                    do: "It is hidden only for whoever reported it.",
                    else:
                      "Nobody else has seen it. If the check got it wrong, you can let it through."}
                </p>
                <div class="review-actions">
                  <%= if item.reported? do %>
                    <.decide id={item.id} pick="remove">Hide for everyone</.decide>
                    <.decide id={item.id} pick="keep" primary>Keep it</.decide>
                  <% else %>
                    <.decide id={item.id} pick="release">
                      {if item.huddl, do: "Send it after all", else: "Let them publish it"}
                    </.decide>
                    <.decide id={item.id} pick="keep" primary>Keep it blocked</.decide>
                  <% end %>
                </div>
              </div>
            </div>
          </div>
        </div>
      </section>
    </div>
    """
  end

  attr :id, :string, required: true
  attr :pick, :string, required: true
  attr :primary, :boolean, default: false
  slot :inner_block, required: true

  defp decide(assigns) do
    ~H"""
    <.button
      variant={if @primary, do: :primary, else: :secondary}
      phx-click="decide"
      phx-value-id={@id}
      phx-value-pick={@pick}
    >
      {render_slot(@inner_block)}
    </.button>
    """
  end

  defp status(%{decided: :release}), do: "Let through"
  defp status(%{decided: :remove}), do: "Hidden"
  defp status(%{decided: :keep, reported?: true}), do: "Kept"
  defp status(%{decided: :keep}), do: "Kept blocked"
  defp status(%{reported?: true}), do: "Reported"
  defp status(%{urgency: :now}), do: "Blocked, nobody saw it"
  defp status(_), do: "Stuck, asked us"
end
