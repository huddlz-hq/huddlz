defmodule HuddlzWeb.Prototype.PublishCheck do
  @moduledoc """
  PROTOTYPE. Reads a new group's or huddl's words before it is published.

  `on_mount {PublishCheck, {:group, ~w(name description)}}` holds the form's
  own "save" until the words pass, then lets it run unchanged.
  """
  use Phoenix.Component
  use HuddlzWeb.Components

  use Phoenix.VerifiedRoutes,
    endpoint: HuddlzWeb.Endpoint,
    router: HuddlzWeb.Router,
    statics: HuddlzWeb.static_paths()

  import Phoenix.LiveView

  alias Huddlz.Prototype
  alias Huddlz.Prototype.{Messaging, RulesCheck}

  def on_mount({place, fields}, _params, _session, socket) do
    socket = assign(socket, :publish_check, %{state: nil, tries: 0})

    if Prototype.on?() do
      {:cont,
       socket
       |> attach_hook(:publish_check, :handle_event, &hold(place, fields, &1, &2, &3))
       |> attach_hook(:publish_check, :handle_async, &heard(place, &1, &2, &3))}
    else
      {:cont, socket}
    end
  end

  # A draft is not published, so nobody else reads it yet.
  defp hold(_place, _fields, "save", %{"intent" => "draft"}, socket), do: {:cont, socket}

  defp hold(place, fields, "save", params, socket) do
    form = Map.get(params, "form", params)
    text = fields |> Enum.map_join("\n", &(form[&1] || "")) |> String.trim()

    cond do
      Messaging.allowed?(text) or socket.assigns.publish_check[:passed] == text ->
        {:cont, socket}

      text == "" ->
        {:cont, socket}

      true ->
        {:halt,
         socket
         |> update_check(%{state: :checking, params: params, text: text})
         |> start_async(:publish_check, fn -> RulesCheck.run(text, place) end)}
    end
  end

  defp hold(place, _fields, "publish_anyway", _params, socket) do
    Messaging.note_decision(
      socket.assigns.current_user,
      place,
      socket.assigns.publish_check.text,
      %{
        verdict: :send,
        opinions: [%{by: "The writer", says: :fine}]
      }
    )

    {:halt, save(socket)}
  end

  defp hold(place, _fields, "ask_staff", _params, socket) do
    check = socket.assigns.publish_check

    Messaging.ask_staff_to_publish(
      socket.assigns.current_user,
      place,
      check.text,
      check.rule,
      check.quote
    )

    {:halt, update_check(socket, %{state: :asked})}
  end

  defp hold(_place, _fields, _event, _params, socket), do: {:cont, socket}

  defp heard(place, :publish_check, {:ok, answer}, socket) do
    check = socket.assigns.publish_check
    Messaging.note_decision(socket.assigns.current_user, place, check.text, answer)
    found = Map.take(answer, [:rule, :quote])

    socket =
      case answer.verdict do
        :send -> save(socket)
        :ask -> update_check(socket, Map.put(found, :state, :ask))
        :later -> update_check(socket, %{state: :later})
        _ -> update_check(socket, Map.merge(found, %{state: :blocked, tries: check.tries + 1}))
      end

    {:halt, socket}
  end

  defp heard(_place, _name, _result, socket), do: {:cont, socket}

  defp save(socket) do
    check = socket.assigns.publish_check
    socket = update_check(socket, %{state: nil, passed: check.text})
    {:noreply, socket} = socket.view.handle_event("save", check.params, socket)
    socket
  end

  defp update_check(socket, changes),
    do: assign(socket, :publish_check, Map.merge(socket.assigns.publish_check, changes))

  attr :check, :map, required: true
  attr :button, :string, required: true

  def publish_answer(assigns) do
    ~H"""
    <p :if={@check.state == :checking} class="convo-quiet" role="status">Checking the words…</p>
    <div :if={@check.state == :ask} class="convo-held" role="alert">
      <p>
        <strong>Publish it as it is?</strong>
        <%= if @check.rule == "gambling" do %>
          “{@check.quote}” means people play for money. That isn't legal everywhere, so check the rules where you live. It's up to you.
        <% else %>
          “{@check.quote}” could read as <strong>{@check.rule}</strong>. It's up to you.
        <% end %>
      </p>
      <div class="convo-buttons">
        <.button variant={:primary} phx-click="publish_anyway">Publish anyway</.button>
      </div>
    </div>
    <div :if={@check.state == :blocked} class="convo-held" role="alert">
      <p>
        <strong>We can't publish this as written.</strong>
        <%= if @check.quote do %>
          “{@check.quote}” looks like
        <% else %>
          This looks like
        <% end %>
        <strong>{@check.rule}</strong>, which the
        <.link
          href={~p"/terms"}
          target="_blank"
          class="convo-inline"
        >Terms of Service</.link>
        don't allow. {if @check.tries > 2,
          do: "Still stuck? Ask us to look at it.",
          else: "Change the words and press #{@button} again."}
      </p>
      <div :if={@check.tries > 2} class="convo-buttons">
        <.button variant={:secondary} phx-click="ask_staff">Ask us</.button>
      </div>
    </div>
    <div :if={@check.state == :asked} class="convo-held" role="status">
      <p>
        <strong>We'll take a look.</strong>
        We'll email you with the answer, usually within a week. If you change the text, it's checked again right away.
      </p>
    </div>
    <div :if={@check.state == :later} class="convo-held" role="status">
      <p>
        <strong>Not published yet.</strong>
        We can't check it right now. Press {@button} again in a moment.
      </p>
    </div>
    """
  end
end
