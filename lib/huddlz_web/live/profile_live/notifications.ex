defmodule HuddlzWeb.ProfileLive.Notifications do
  @moduledoc """
  Notifications page: what the user hears about, and when.

  First come the times they hear about huddlz ahead at: before they RSVP, next to
  the announcement itself, and after. Each time has its own email button, and a
  phone button for people with notifications on in the app.

  Below those, renders one switch per remaining activity entry in
  `Huddlz.Notifications.Triggers`.
  Each switch saves as soon as it is flipped, merging that one key onto
  `User.notification_preferences` through the
  `:update_notification_preferences` action, and the row confirms with a
  fading "Saved". Transactional triggers are listed as always sent, without
  controls.

  Digest triggers are registered but have no senders yet (issue #561), so
  the page hides them rather than offering switches that do nothing. Saved
  digest preferences are kept for when they ship.
  """

  use HuddlzWeb, :live_view

  @lists %{
    "coming_up_times" => {:coming_up_times, :huddl_coming_up},
    "reminder_times" => {:reminder_times, :huddl_reminder}
  }
  @units %{"minutes" => 1, "hours" => 60, "days" => 1440, "weeks" => 10_080}
  @quick_times [30, 60, 180, 300, 720, 1440, 2880, 10_080, 20_160]
  # These have their place in the lists of times.
  @in_lists ~w(huddl_new huddl_coming_up huddl_reminder)a

  @hosting ~w(rsvp_received rsvp_cancelled message_reported group_member_joined)a
  @membership ~w(group_invitation group_member_added group_role_changed group_join_suggestion account_role_changed)a

  import HuddlzWeb.Components.Input, only: [toggle: 1]

  alias Huddlz.Accounts
  alias Huddlz.Accounts.User
  alias Huddlz.Accounts.User.Validations.TimesAhead
  alias Huddlz.Notifications
  alias Huddlz.Notifications.DateTimeFormatter
  alias Huddlz.Notifications.PushDevice
  alias Huddlz.Notifications.Triggers
  alias HuddlzWeb.Layouts

  on_mount {HuddlzWeb.LiveUserAuth, :live_user_required}
  on_mount {HuddlzWeb.LiveUserAuth, :app}

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user

    {:ok,
     socket
     |> assign(:page_title, "Email settings")
     |> assign(:form, preferences_form(user))
     |> assign(:phone?, Ash.exists?(PushDevice, actor: user))
     |> assign(:adding, nil)
     |> assign(:time_error, nil)
     |> assign(:saved, nil)
     |> assign(:failed, nil)
     |> assign(:save_seq, 0)}
  end

  @impl true
  def handle_event("toggle", %{"_target" => ["prefs", key], "prefs" => prefs}, socket) do
    user = socket.assigns.current_user
    enabled = Map.get(prefs, key) == "true"

    user
    |> Ash.Changeset.for_update(
      :update_notification_preferences,
      %{preferences: %{key => enabled}},
      actor: user
    )
    |> Ash.update()
    |> case do
      {:ok, updated_user} -> {:noreply, answer(socket, updated_user, saved: key, failed: nil)}
      {:error, _changeset} -> {:noreply, answer(socket, user, saved: nil, failed: key)}
    end
  end

  def handle_event("toggle", _params, socket), do: {:noreply, socket}

  def handle_event("switch", %{"channel" => channel, "key" => key, "on" => on}, socket) do
    user = socket.assigns.current_user
    preferences = %{key => on == "true"}

    saved =
      case channel do
        "email" ->
          Accounts.update_notification_preferences(user, %{preferences: preferences}, actor: user)

        "phone" ->
          Accounts.update_push_preferences(user, preferences, actor: user)
      end

    case saved do
      {:ok, user} -> {:noreply, answer(socket, user, saved: key, failed: nil)}
      {:error, _error} -> {:noreply, answer(socket, user, saved: nil, failed: key)}
    end
  end

  def handle_event("open", %{"list" => list}, socket) do
    adding = if socket.assigns.adding != list, do: list
    {:noreply, assign(socket, adding: adding, time_error: nil)}
  end

  def handle_event("add", %{"list" => list} = params, socket) do
    {field, trigger} = Map.fetch!(@lists, list)
    minutes = minutes(params)
    saved = Triggers.preference_key({trigger, minutes})

    {:noreply, choose(socket, field, &Enum.sort([minutes | &1], :desc), saved)}
  end

  def handle_event("remove", %{"list" => list, "minutes" => minutes}, socket) do
    {field, _trigger} = Map.fetch!(@lists, list)

    {:noreply, choose(socket, field, &(&1 -- [String.to_integer(minutes)]), nil)}
  end

  defp minutes(%{"minutes" => minutes}), do: String.to_integer(minutes)

  defp minutes(%{"number" => number, "unit" => unit}) do
    case Integer.parse(number) do
      {number, ""} -> number * Map.fetch!(@units, unit)
      _ -> 0
    end
  end

  defp choose(socket, field, change, saved) do
    user = with_latest_times(socket.assigns.current_user)
    times = user |> Map.fetch!(field) |> change.()

    case Accounts.choose_times(user, %{field => times}, actor: user) do
      {:ok, user} ->
        socket |> assign(adding: nil, time_error: nil) |> answer(user, saved: saved, failed: nil)

      {:error, %{errors: [%{message: message} | _]}} ->
        assign(socket, current_user: user, time_error: message)
    end
  end

  # Someone can change their times on another device while this page is open.
  defp with_latest_times(user) do
    latest =
      user
      |> Ash.reload!(actor: user)
      |> Map.take(~w(coming_up_times reminder_times notification_preferences push_preferences)a)

    Map.merge(user, latest)
  end

  @impl true
  def handle_info({:account_changed, _id}, socket),
    do: {:noreply, assign(socket, :form, preferences_form(socket.assigns.current_user))}

  defp answer(socket, user, outcome) do
    socket
    |> assign(:current_user, user)
    |> assign(:form, preferences_form(user))
    |> assign(outcome)
    |> update(:save_seq, &(&1 + 1))
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      unread_notification_count={@unread_notification_count}
      sidebar_owned_groups={@sidebar_owned_groups}
      active="preferences"
    >
      <.page_head title="Email settings">
        Choose which emails huddlz sends you. Changes save as you flip them.
      </.page_head>

      <div class="settings-stack times-stack">
        <.times_panel
          :for={list <- time_lists()}
          {list}
          current_user={@current_user}
          phone?={@phone?}
          adding={@adding}
          time_error={@time_error}
          saved={@saved}
          failed={@failed}
          save_seq={@save_seq}
        />
      </div>

      <%!-- Switches save as they are flipped, so a reconnecting page must not send
            what it still shows: that may have been changed elsewhere since. --%>
      <form
        id="notification-preferences"
        phx-change="toggle"
        phx-auto-recover="ignore"
        class="settings-stack"
      >
        <.category_panel
          :for={{title, description, triggers} <- activity_panels()}
          title={title}
          description={description}
          triggers={triggers}
          form={@form}
          saved={@saved}
          failed={@failed}
          save_seq={@save_seq}
        />

        <.always_sent_panel triggers={always_sent(@current_user)} />
      </form>
    </Layouts.app>
    """
  end

  attr :title, :string, required: true
  attr :description, :string, required: true
  attr :list, :string, required: true, doc: "which of the person's lists of times it shows"

  attr :first, :any,
    default: nil,
    doc: "a trigger that isn't a time and heads the list, and its name"

  attr :add, :string, required: true
  attr :current_user, :any, required: true
  attr :phone?, :boolean, required: true
  attr :adding, :string, default: nil
  attr :time_error, :string, default: nil
  attr :saved, :string, default: nil
  attr :failed, :string, default: nil
  attr :save_seq, :integer, required: true

  defp times_panel(assigns) do
    {field, trigger} = Map.fetch!(@lists, assigns.list)
    times = assigns.current_user |> Map.fetch!(field) |> Enum.sort(:desc)
    named = Enum.map(times, &{{trigger, &1}, "#{DateTimeFormatter.span(&1)} before", &1})
    first = with {trigger, name} <- assigns.first, do: {trigger, name, nil}

    assigns =
      assign(assigns,
        rows: List.wrap(first) ++ named,
        full?: length(times) >= TimesAhead.most(),
        quick: @quick_times -- times,
        units: ~w(minutes hours days weeks)
      )

    ~H"""
    <section class="panel" aria-labelledby={"#{@list}-title"}>
      <.panel_head id={"#{@list}-title"} title={@title} sub={@description} />
      <ul class="settings-list row-list pref-list">
        <li :for={{trigger, name, minutes} <- @rows} class="row pref-row">
          <div class="time-name">
            <span class="row-title">{name}</span>
            <.outcome
              key={Triggers.preference_key(trigger)}
              saved={@saved}
              failed={@failed}
              save_seq={@save_seq}
            />
          </div>
          <div class="pref-control">
            <.channel
              name="Email"
              icon="hero-envelope"
              time={name}
              trigger={trigger}
              on={Notifications.preference_for(@current_user, trigger)}
            />
            <.channel
              :if={@phone?}
              name="Phone"
              icon="hero-device-phone-mobile"
              time={name}
              trigger={trigger}
              on={Notifications.push_preference_for(@current_user, trigger)}
            />
            <button
              :if={minutes}
              type="button"
              class="time-remove"
              aria-label={"Remove #{name}"}
              phx-click={JS.focus(to: "#add-to-#{@list}") |> JS.push("remove")}
              phx-value-list={@list}
              phx-value-minutes={minutes}
            >
              <.icon name="hero-x-mark" class="size-5" />
            </button>
          </div>
        </li>
      </ul>
      <%!-- Takes the focus when the button just pressed goes away. --%>
      <div id={"add-to-#{@list}"} class="time-add" tabindex="-1">
        <p :if={@full?} class="meta">
          That's all {TimesAhead.most()}. Remove one to add another.
        </p>
        <.button
          :if={!@full?}
          phx-click="open"
          phx-value-list={@list}
          aria-expanded={to_string(@adding == @list)}
        >
          {@add}
        </.button>
        <div :if={@adding == @list} id={"#{@list}-picker"} class="time-picker">
          <div class="chip-group">
            <.chip
              :for={minutes <- @quick}
              phx-click={JS.focus(to: "#add-to-#{@list}") |> JS.push("add")}
              phx-value-list={@list}
              phx-value-minutes={minutes}
            >
              {DateTimeFormatter.span(minutes)}
            </.chip>
          </div>
          <%!-- Ignored so that a refused time stays as typed. --%>
          <form id={"#{@list}-form"} class="time-own" phx-submit="add" phx-update="ignore">
            <input type="hidden" name="list" value={@list} />
            <input
              type="number"
              name="number"
              min="1"
              inputmode="numeric"
              class="form-input"
              aria-label="How many"
              value="4"
            />
            <select name="unit" class="form-select" aria-label="Unit">
              <option :for={unit <- @units} value={unit} selected={unit == "hours"}>{unit}</option>
            </select>
            <span>before</span>
            <.button type="submit" variant={:primary}>Add</.button>
          </form>
          <p :if={@time_error} class="form-error" role="alert">{@time_error}</p>
        </div>
      </div>
    </section>
    """
  end

  attr :name, :string, required: true
  attr :icon, :string, required: true
  attr :time, :string, required: true
  attr :trigger, :any, required: true
  attr :on, :boolean, required: true

  defp channel(assigns) do
    ~H"""
    <.chip
      active={@on}
      aria-pressed={to_string(@on)}
      aria-label={"#{@name}: #{@time}"}
      phx-click="switch"
      phx-value-channel={String.downcase(@name)}
      phx-value-key={Triggers.preference_key(@trigger)}
      phx-value-on={to_string(!@on)}
    >
      <.icon name={@icon} class="size-4" />{@name}
    </.chip>
    """
  end

  attr :key, :string, required: true
  attr :saved, :string, default: nil
  attr :failed, :string, default: nil
  attr :save_seq, :integer, required: true

  defp outcome(assigns) do
    ~H"""
    <span
      :if={@saved == @key}
      id={"pref-saved-#{@key}-#{@save_seq}"}
      class="pref-saved"
      role="status"
    >
      Saved
    </span>
    <span :if={@failed == @key} class="pref-failed" role="alert">
      Couldn't save. Try again.
    </span>
    """
  end

  attr :title, :string, required: true
  attr :description, :string, required: true
  attr :triggers, :list, required: true
  attr :form, Phoenix.HTML.Form, required: true
  attr :saved, :string, default: nil
  attr :failed, :string, default: nil
  attr :save_seq, :integer, required: true

  defp category_panel(assigns) do
    ~H"""
    <div class="panel">
      <.panel_head title={@title} sub={@description} />
      <div class="settings-list row-list pref-list">
        <div :for={{trigger, entry} <- @triggers} class="row pref-row">
          <label class="row-title" for={@form[Triggers.preference_key(trigger)].id}>
            {entry.label}
          </label>
          <div class="pref-control">
            <.outcome
              key={Triggers.preference_key(trigger)}
              saved={@saved}
              failed={@failed}
              save_seq={@save_seq}
            />
            <%!-- Patch the switch on every failed attempt even when its saved value is unchanged. --%>
            <.toggle
              field={@form[Triggers.preference_key(trigger)]}
              label={entry.label}
              labelled_externally
              data-save-failure={if @failed == Triggers.preference_key(trigger), do: @save_seq}
            />
          </div>
        </div>
      </div>
    </div>
    """
  end

  attr :triggers, :list, required: true

  defp always_sent_panel(assigns) do
    ~H"""
    <div class="panel">
      <.panel_head
        title="Always sent"
        sub="Account and huddl essentials. These go out no matter what."
      />
      <ul id="always-sent" class="always-sent">
        <li :for={{_trigger, entry} <- @triggers}>
          <.icon name="hero-lock-closed" class="size-4" />
          <span>{entry.label}</span>
        </li>
      </ul>
    </div>
    """
  end

  defp preferences_form(user) do
    Triggers.by_category(:activity)
    |> Map.new(fn {trigger, _entry} ->
      {Triggers.preference_key(trigger), Notifications.preference_for(user, trigger)}
    end)
    |> to_form(as: :prefs)
  end

  defp always_sent(user) do
    Enum.filter(triggers(:transactional), fn {trigger, _entry} ->
      User.admin?(user) or not Triggers.for_staff?(trigger)
    end)
  end

  defp time_lists do
    [
      %{
        title: "New huddlz in your groups",
        description: "These stop once you RSVP. In a series, each date counts on its own.",
        list: "coming_up_times",
        first: {:huddl_new, "When it's announced"},
        add: "Add another time"
      },
      %{
        title: "Reminders",
        description: "Before huddlz you've RSVPd to.",
        list: "reminder_times",
        add: "Add a reminder"
      }
    ]
  end

  # The activity emails by the part someone plays in them. What isn't named
  # above is about huddlz they go to, so a new email always has a place.
  defp activity_panels do
    by_part =
      Enum.group_by(triggers(:activity), fn {trigger, _entry} ->
        cond do
          trigger in @in_lists -> :in_lists
          trigger in @hosting -> :hosting
          trigger in @membership -> :membership
          true -> :going
        end
      end)

    [
      {"When you're going", "Your RSVP and changes to your plans.", by_part.going},
      {"When you're hosting", "What people do in the groups and huddlz you organize.",
       by_part.hosting},
      {"Your groups and account", "Invitations and changes to your role.", by_part.membership}
    ]
  end

  defp triggers(category) do
    category |> Triggers.by_category() |> Enum.sort_by(fn {_trigger, entry} -> entry.label end)
  end
end
