defmodule HuddlzWeb.AdminLive.Outside do
  @moduledoc """
  How Outside is doing while it is an experiment, at `/admin/outside`: how
  people use it next to Discover, over a period kept in the URL as `?period=`,
  what they say about it, and the neighborhoods there are.
  """
  use HuddlzWeb, :live_view

  alias Huddlz.Accounts
  alias Huddlz.Communities.Periods
  alias Huddlz.Outside
  alias HuddlzWeb.Layouts

  # `:app` first, as on the other admin pages: the gate decides on the role it reads.
  on_mount {HuddlzWeb.LiveUserAuth, :app}
  on_mount {HuddlzWeb.LiveUserAuth, :admin_required}

  @impl true
  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user

    feedback =
      Outside.list_feedback!(actor: actor, query: [sort: [updated_at: :desc]], load: [:user])

    {likes, dislikes} = Enum.split_with(feedback, & &1.likes)

    {:ok,
     socket
     |> assign(
       page_title: "Outside",
       feedback: feedback,
       likes: length(likes),
       dislikes: length(dislikes),
       open_report_count: Accounts.count_account_reports!(false, actor: actor)
     )
     |> load_neighborhoods()}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    period = Periods.parse_period(params["period"])
    usage = Outside.usage!(period, actor: socket.assigns.current_user)
    {:noreply, assign(socket, period: period, usage: usage)}
  end

  @impl true
  def handle_event("rename", %{"neighborhood" => id, "name" => name}, socket),
    do: change(socket, id, &Outside.rename_neighborhood(&1, name, actor: &2), "Renamed.")

  def handle_event("hide", %{"id" => id}, socket),
    do: change(socket, id, &Outside.hide_neighborhood(&1, actor: &2), "Hidden.")

  def handle_event("show", %{"id" => id}, socket),
    do: change(socket, id, &Outside.show_neighborhood(&1, actor: &2), "It’s back.")

  defp change(%{assigns: %{neighborhoods: all, current_user: actor}} = socket, id, change, done) do
    with %{} = neighborhood <- Enum.find(all, &(&1.id == id)),
         {:ok, _} <- change.(neighborhood, actor) do
      {:noreply, socket |> put_flash(:info, done) |> load_neighborhoods()}
    else
      _error -> {:noreply, put_flash(socket, :error, "That didn’t work. Please try again.")}
    end
  end

  defp load_neighborhoods(socket) do
    assign(
      socket,
      :neighborhoods,
      Outside.list_neighborhoods!(
        actor: socket.assigns.current_user,
        query: [sort: [inserted_at: :desc, name: :asc]],
        load: [:area]
      )
    )
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      unread_notification_count={@unread_notification_count}
      sidebar_owned_groups={@sidebar_owned_groups}
      active="admin"
      active_admin_section={:outside}
      open_report_count={@open_report_count}
    >
      <.page_head title="Outside">
        Whether people prefer it to Discover, and what they say about it.
        <:actions>
          <.period_tabs
            periods={Periods.periods()}
            period={@period}
            path={&~p"/admin/outside?period=#{&1}"}
          />
        </:actions>
      </.page_head>

      <section id="outside-usage" class="panel">
        <.panel_head title={verdict(@usage.both)} sub={same_days(@usage.both)} />
        <table class="outside-compare">
          <thead>
            <tr>
              <th scope="col"><span class="sr-only">What people did</span></th>
              <th scope="col">Outside</th>
              <th scope="col">Discover</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={{label, figure} <- rows()}>
              <th scope="row">{label}</th>
              <td :for={page <- [@usage.outside, @usage.discover]}>
                <% {count, beside} = figure.(page) %>
                {count} <small :if={beside}>{beside}</small>
              </td>
            </tr>
          </tbody>
        </table>
        <p class="muted">
          A visit is one person on one day, administrators not counted. Only people who were signed in
          can be recognized on another day.{measured_since(@usage.measured_since)}
        </p>
        <p>
          In this period people left {ngettext("1 wave", "%{count} waves", @usage.waves)} and
          made {ngettext("1 character", "%{count} characters", @usage.characters)}.
        </p>
      </section>

      <section class="panel">
        <.panel_head title="What people say" sub={"#{@likes} like it, #{@dislikes} don’t"} />
        <ul :if={@feedback != []} class="row-list">
          <li :for={%{user: user} = answer <- @feedback} class="outside-answer">
            <p>
              <strong>{user.display_name}</strong>
              {if answer.likes, do: "likes it", else: "doesn’t like it"}
              <span class="muted">{Calendar.strftime(answer.updated_at, "%b %-d, %Y")}</span>
            </p>
            <p :if={answer.words}>{answer.words}</p>
          </li>
        </ul>
      </section>

      <section class="panel">
        <.panel_head
          title="Neighborhoods"
          sub="One is made by itself, within half an hour or so, when a public huddl is coming up in a new part of town. Its name comes from the map, so it may need a better one."
        />
        <ul class="row-list">
          <li :for={neighborhood <- @neighborhoods} id={"neighborhood-#{neighborhood.id}"}>
            <form
              id={"rename-#{neighborhood.id}"}
              class="outside-neighborhood"
              phx-submit="rename"
            >
              <input type="hidden" name="neighborhood" value={neighborhood.id} />
              <input
                type="text"
                name="name"
                value={neighborhood.name}
                maxlength="60"
                aria-label={"Name of #{neighborhood.name}"}
                class="form-input"
              />
              <span class="muted">{neighborhood.area.name}</span>
              <.button type="submit" variant={:secondary}>Rename</.button>
              <.button
                type="button"
                variant={:secondary}
                phx-click={if neighborhood.hidden, do: "show", else: "hide"}
                phx-value-id={neighborhood.id}
                aria-label={"#{if neighborhood.hidden, do: "Show", else: "Hide"} #{neighborhood.name}"}
              >
                {if neighborhood.hidden, do: "Show", else: "Hide"}
              </.button>
            </form>
          </li>
        </ul>
      </section>
    </Layouts.app>
    """
  end

  # The people who know both can prefer one.
  defp verdict(%{outside: 0, discover: 0, same: 0}), do: "Nobody has used both pages yet"

  defp verdict(%{outside: outside, discover: discover}) when outside > discover,
    do: "More people prefer Outside"

  defp verdict(%{outside: outside, discover: discover}) when outside < discover,
    do: "More people prefer Discover"

  defp verdict(_even), do: "As many people prefer Outside as Discover"

  defp same_days(%{outside: 0, discover: 0, same: 0}), do: nil

  defp same_days(%{outside: outside, discover: discover, same: same}) do
    "Of #{ngettext("1 person", "%{count} people", outside + discover + same)} who used both, " <>
      "#{outside} came to Outside on more days, #{discover} to Discover, and #{same} to both as often."
  end

  defp rows do
    [
      {"Visits", &{&1.visits, &1.previous && "#{&1.previous} before that"}},
      {"Opened a huddl from there", &{&1.opened, share(&1.opened, &1.visits)}},
      {"RSVPd to it", &{&1.rsvped, share(&1.rsvped, &1.visits)}},
      {"Signed-in people", &{&1.people, nil}},
      {"Came back another day", &{&1.came_back, share(&1.came_back, &1.people)}}
    ]
  end

  defp share(_count, 0), do: nil
  defp share(count, of), do: "#{round(count * 100 / of)}%"

  defp measured_since(nil), do: ""
  defp measured_since(day), do: " Counting began on #{Calendar.strftime(day, "%B %-d, %Y")}."
end
