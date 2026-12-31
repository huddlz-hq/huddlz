defmodule HuddlzWeb.ProfileLive.Notifications do
  @moduledoc """
  Notifications page: the user's email notification preferences.

  Renders one switch per activity entry in `Huddlz.Notifications.Triggers`.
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

  @hosting ~w(rsvp_received rsvp_cancelled message_reported group_member_joined)a
  @membership ~w(group_invitation group_member_added group_role_changed group_join_suggestion account_role_changed)a

  import HuddlzWeb.Components.Input, only: [toggle: 1]

  alias Huddlz.Accounts.User
  alias Huddlz.Notifications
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

      <form id="notification-preferences" phx-change="toggle" class="settings-stack">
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
            <span
              :if={@saved == Triggers.preference_key(trigger)}
              id={"pref-saved-#{Triggers.preference_key(trigger)}-#{@save_seq}"}
              class="pref-saved"
              role="status"
            >
              Saved
            </span>
            <span :if={@failed == Triggers.preference_key(trigger)} class="pref-failed" role="alert">
              Couldn't save. Try again.
            </span>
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

  # The activity emails by the part someone plays in them. What isn't named
  # above is about huddlz they go to, so a new email always has a place.
  defp activity_panels do
    by_part =
      Enum.group_by(triggers(:activity), fn {trigger, _entry} ->
        cond do
          trigger in @hosting -> :hosting
          trigger in @membership -> :membership
          true -> :going
        end
      end)

    [
      {"When you're going", "New huddlz, reminders, and changes to your plans.", by_part.going},
      {"When you're hosting", "What people do in the groups and huddlz you organize.",
       by_part.hosting},
      {"Your groups and account", "Invitations and changes to your role.", by_part.membership}
    ]
  end

  defp triggers(category) do
    category |> Triggers.by_category() |> Enum.sort_by(fn {_trigger, entry} -> entry.label end)
  end
end
