defmodule HuddlzWeb.WatchLive do
  @moduledoc """
  LiveView at `/watch`, the "Neighborhood watch": the groups the signed-in
  person is watching without having joined, each with a few words on how it's
  doing. The words come only from huddlz and RSVP counts anyone can see.
  """
  use HuddlzWeb, :live_view

  alias Huddlz.Communities
  alias HuddlzWeb.HuddlSchedule
  alias HuddlzWeb.Layouts

  on_mount {HuddlzWeb.LiveUserAuth, :live_user_required}
  on_mount {HuddlzWeb.LiveUserAuth, :app}

  @impl true
  def mount(_params, _session, socket) do
    {:ok, socket |> assign(:page_title, "Neighborhood watch") |> load_watches()}
  end

  @impl true
  def handle_event("join_group", %{"id" => group_id}, socket) do
    user = socket.assigns.current_user

    case Communities.join_group(group_id, %{source: :watch_page}, actor: user, load: [:group]) do
      {:ok, %{group: group}} ->
        {:noreply, socket |> put_flash(:info, "You joined #{group.name}.") |> load_watches()}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Couldn't join the group. Please try again.")}
    end
  end

  def handle_event("unwatch_group", %{"id" => watch_id}, socket) do
    watch = Enum.find(socket.assigns.watches, &(&1.id == watch_id))

    case Communities.unwatch_group(watch, actor: socket.assigns.current_user) do
      :ok ->
        {:noreply,
         socket |> put_flash(:info, "You stopped watching #{watch.group.name}.") |> load_watches()}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Couldn't save that. Please try again.")}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      unread_notification_count={@unread_notification_count}
      sidebar_owned_groups={@sidebar_owned_groups}
      active="watch"
    >
      <.page_head title="Neighborhood watch">
        See how groups are doing before you join. They don't know you're watching.
      </.page_head>

      <%!-- Takes the keyboard focus when a row goes away. --%>
      <div id="watches" tabindex="-1">
        <.empty_state
          :if={@watches == []}
          icon="hero-home"
          title="You're not watching any groups yet"
          data-first-run
        >
          Open a group you're curious about and choose Watch. You'll see how it's doing here.
          <:action>
            <.button variant={:primary} navigate={~p"/discover?scope=groups"}>
              <.icon name="hero-magnifying-glass" class="size-4" /> Browse groups
            </.button>
          </:action>
        </.empty_state>

        <div :if={@watches != []} class="panel row-list">
          <.watched_group :for={watch <- @watches} watch={watch} group={watch.group} />
        </div>
      </div>
    </Layouts.app>
    """
  end

  attr :watch, :map, required: true
  attr :group, :map, required: true

  defp watched_group(%{group: group} = assigns) do
    assigns = assign(assigns, next: group.next_huddl, last: List.first(group.recent_huddlz))

    ~H"""
    <article id={"watching-#{@group.id}"} class="row watch-row">
      <.group_cover id={"watching-cover-#{@group.id}"} group={@group} variant={:thumb} />
      <div class="watch-copy">
        <h2 class="row-title">
          <.link navigate={~p"/groups/#{@group.slug}"}>{@group.name}</.link>
        </h2>
        <p><strong>{doing(@group)}.</strong> {lately(@group.recent_huddlz)}</p>
        <p :if={@next}>
          {if @next.status == :in_progress, do: "Happening now", else: "Next"}:
          <.link navigate={~p"/groups/#{@group.slug}/huddlz/#{@next.id}"}>{@next.title}</.link>
          on {HuddlSchedule.short_date(@next)} · {@next.rsvp_count} going
        </p>
        <p :if={!@next}>
          Nothing public planned right now.
          <span :if={@last}>The last huddl was {HuddlSchedule.short_date(@last)}.</span>
        </p>
      </div>
      <div class="watch-actions">
        <.button
          variant={:secondary}
          phx-click={JS.focus(to: "#watches") |> JS.push("join_group")}
          phx-value-id={@group.id}
          aria-label={"Join group: #{@group.name}"}
          phx-disable-with="Joining..."
        >
          Join group
        </.button>
        <.button
          variant={:muted}
          phx-click={JS.focus(to: "#watches") |> JS.push("unwatch_group")}
          phx-value-id={@watch.id}
          aria-label={"Stop watching #{@group.name}"}
          phx-disable-with="Stopping..."
        >
          Stop watching
        </.button>
      </div>
    </article>
    """
  end

  defp doing(%{recent_huddlz: recent, next_huddl: next} = group) do
    count = length(recent)
    new? = weeks_since(group.created_at) < 12
    met_lately? = recent != [] and weeks_since(hd(recent).starts_at) < 6

    cond do
      is_nil(next) and not met_lately? and not new? -> "Gone quiet"
      count >= 10 -> "Going strong"
      count >= 3 -> "Steady"
      new? -> "Just starting out"
      true -> "Now and then"
    end
  end

  defp weeks_since(time), do: DateTime.diff(DateTime.utc_now(), time, :day) / 7

  defp lately([]), do: "No public huddlz in the last 12 weeks."

  defp lately([huddl]),
    do: "1 huddl in the last 12 weeks, with #{rsvps(huddl.rsvp_count)}."

  defp lately(recent) do
    each = round(Enum.sum_by(recent, & &1.rsvp_count) / length(recent))
    "#{length(recent)} huddlz in the last 12 weeks, with about #{rsvps(each)} each."
  end

  defp rsvps(count), do: ngettext("1 RSVP", "%{count} RSVPs", count)

  defp load_watches(socket) do
    watches =
      Communities.list_group_watches!(
        actor: socket.assigns.current_user,
        load: [
          group: [
            :current_image_url,
            recent_huddlz: [:rsvp_count],
            next_huddl: [:rsvp_count, :status]
          ]
        ]
      )

    assign(socket, :watches, watches)
  end
end
