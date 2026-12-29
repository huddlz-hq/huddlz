defmodule HuddlzWeb.Prototype.BarLive do
  @moduledoc """
  PROTOTYPE. The strip along the bottom: who you are, a click to be someone
  else, and what the rules check just decided and why.
  """
  use HuddlzWeb, :live_view

  alias Huddlz.Prototype.{Messaging, People, RulesCheck}

  @impl true
  def mount(_params, session, socket) do
    if connected?(socket), do: Phoenix.PubSub.subscribe(Huddlz.PubSub, Messaging.topic())

    {:ok,
     socket
     |> assign(:cast, People.cast())
     |> assign(:me, session["user_id"])
     |> assign(:open, false)
     |> assign(:log, Messaging.state().log), layout: false}
  end

  @impl true
  def handle_info(:messages_changed, socket),
    do: {:noreply, assign(socket, :log, Messaging.state().log)}

  @impl true
  def handle_event("toggle", _params, socket),
    do: {:noreply, assign(socket, :open, not socket.assigns.open)}

  def handle_event("start_over", _params, socket) do
    Messaging.start_over()
    {:noreply, redirect(socket, to: "/dev/messaging")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <aside id="prototype-bar" aria-label="Prototype">
      <div :if={@open} class="proto-log">
        <p :if={@log == []} class="convo-quiet">Nothing has been checked yet. Write something.</p>
        <div :for={entry <- @log} class="proto-entry">
          <p><b>{entry.who}</b> · {entry.place} · “{entry.text}”</p>
          <p class="convo-quiet">{explain(entry)}</p>
        </div>
      </div>
      <div class="proto-row">
        <span class="proto-tag">Prototype</span>
        <nav aria-label="Be someone else">
          <a
            :for={person <- @cast}
            href={"/dev/messaging/as/#{person.key}"}
            class={person.user.id == @me && "on"}
            aria-current={person.user.id == @me && "true"}
          >
            {first_name(person.user)}<small>{person.part}</small>
          </a>
        </nav>
        <span class="proto-links">
          <button type="button" phx-click="toggle" aria-expanded={to_string(@open)}>
            What the check said
          </button>
          <a href="/dev/mailbox" target="_blank">Emails</a>
          <button type="button" phx-click="start_over">Start over</button>
        </span>
      </div>
      <p class="proto-last">
        <%= case @log do %>
          <% [last | _] -> %>
            Last check, “{String.slice(last.text, 0, 48)}{if String.length(last.text) > 48, do: "…"}”: {explain(
              last
            )}
          <% [] -> %>
            Checks use {RulesCheck.reader().label()}. Messages are gone when the server stops.
        <% end %>
      </p>
    </aside>
    """
  end

  defp first_name(user), do: user.display_name |> String.split() |> hd()

  defp explain(entry) do
    steps = Enum.map(entry.opinions, &"#{&1.by}: #{says(&1)}")
    Enum.join(steps ++ [outcome(entry.verdict)], " → ")
  end

  defp says(%{says: :fine}), do: "fine"
  defp says(%{says: :unsure} = o), do: "not sure, “#{o.quote}”"
  defp says(%{says: :breaks} = o), do: "breaks a rule, “#{o.quote}”"
  defp says(%{says: :danger} = o), do: "reads as #{o.rule}, “#{o.quote}”"
  defp says(%{says: :error} = o), do: o[:why] || "no answer"

  defp outcome(:send), do: "goes out"
  defp outcome(:ask), do: "the writer decides"
  defp outcome(:block), do: "blocked"
  defp outcome(:alert), do: "blocked, staff told"
  defp outcome(:later), do: "waits"
end
