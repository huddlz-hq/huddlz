defmodule HuddlzWeb.WatchLive do
  @moduledoc """
  LiveView at `/watch`, the "Neighborhood watch": the groups the signed-in
  person is watching without having joined, each a house on their street. What
  a group has coming up comes first, how it has been doing second, and both
  come only from huddlz and RSVP counts anyone can see.

  Someone new gives their city, which is saved as their home search location,
  and picks from the groups near it until they are watching a few.
  """
  use HuddlzWeb, :live_view

  import HuddlzWeb.Components.House
  import HuddlzWeb.GroupUpdates, only: [follow_groups: 3, skip_waiting_huddl_changes: 0]
  import HuddlzWeb.Moments

  alias Huddlz.Accounts
  alias Huddlz.Communities
  alias HuddlzWeb.HuddlSchedule
  alias HuddlzWeb.Layouts

  @plans_shown 3
  @a_few 3
  @huddl_loads [:rsvp_count, :status, :attendance_state]
  @next_huddl [next_huddl: @huddl_loads]
  @group_loads [
                 :current_image_url,
                 recent_huddlz: [:rsvp_count],
                 coming_huddlz: @huddl_loads
               ] ++ @next_huddl

  on_mount {HuddlzWeb.LiveUserAuth, :live_user_required}
  on_mount {HuddlzWeb.LiveUserAuth, :app}
  on_mount {HuddlzWeb.LiveUserAuth, {:participation, ~w(watch_group join_group)}}

  @impl true
  def mount(_params, _session, socket) do
    record_use(socket)

    {:ok,
     socket
     |> assign(page_title: "Neighborhood watch", nearby: [], asking?: false)
     |> assign(day: nil, moved_in: nil)
     |> load()}
  end

  # An administrator viewing huddlz as someone is not that person using it.
  defp record_use(%{assigns: %{current_user: user, impersonation: nil}} = socket) do
    if HuddlzWeb.LiveUserAuth.first_mount?(socket),
      do: Communities.record_watch_day(Date.utc_today(), actor: user)
  end

  defp record_use(_socket), do: :ok

  @impl true
  def handle_event("watch_group", %{"id" => group_id}, socket) do
    case Communities.watch_group(group_id, actor: socket.assigns.current_user) do
      {:ok, _watch} -> {:noreply, socket |> assign(day: nil, moved_in: group_id) |> load()}
      {:error, _reason} -> {:noreply, couldnt_save(socket)}
    end
  end

  def handle_event("join_group", %{"id" => group_id}, socket) do
    user = socket.assigns.current_user

    case Communities.join_group(group_id, %{source: :watch_page}, actor: user, load: [:group]) do
      {:ok, %{group: group}} ->
        {:noreply, socket |> put_flash(:info, "You joined #{group.name}.") |> load()}

      {:error, _reason} ->
        {:noreply, put_flash(socket, :error, "Couldn't join the group. Please try again.")}
    end
  end

  def handle_event("unwatch_group", %{"id" => watch_id}, socket) do
    watch = Enum.find(socket.assigns.watches, &(&1.id == watch_id))

    case Communities.unwatch_group(watch, actor: socket.assigns.current_user) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(:info, "You stopped watching #{watch.group.name}.")
         |> update(:settled, &List.delete(&1, watch.group_id))
         |> load()}

      {:error, _reason} ->
        {:noreply, couldnt_save(socket)}
    end
  end

  def handle_event("change_city", _params, socket),
    do: {:noreply, update(socket, :asking?, &(!&1))}

  def handle_event("pick_day", params, socket) do
    day = Enum.find(socket.assigns.days, &(Date.to_iso8601(&1) == params["day"]))
    # Picking the same day again is how to let go of it.
    {:noreply, assign(socket, day: if(day != socket.assigns.day, do: day), moved_in: nil)}
  end

  @impl true
  def handle_info({:location_selected, "location-autocomplete", place}, socket) do
    %{display_text: text, latitude: lat, longitude: lng, time_zone: time_zone} = place
    user = socket.assigns.current_user

    case Accounts.update_home_location(user, text, lat, lng, time_zone, actor: user) do
      {:ok, user} ->
        {:noreply,
         socket
         |> assign(current_user: user, asking?: false)
         |> put_flash(:info, "#{city(user)} is saved to your profile. Discover starts there too.")
         |> load()}

      {:error, _reason} ->
        {:noreply, couldnt_save(socket)}
    end
  end

  def handle_info({:location_cleared, "location-autocomplete"}, socket), do: {:noreply, socket}

  def handle_info({change, _id}, socket)
      when change in [:huddl_changed, :group_changed, :group_membership_changed] do
    skip_waiting_huddl_changes()
    {:noreply, load(socket)}
  end

  def handle_info(:moment_passed, socket), do: {:noreply, load(socket)}

  defp couldnt_save(socket),
    do: put_flash(socket, :error, "Couldn't save that. Please try again.")

  defp load(%{assigns: %{current_user: user}} = socket) do
    watches =
      [actor: user, load: [group: @group_loads]]
      |> Communities.list_group_watches!()
      |> Enum.sort_by(&soonest(&1.group))

    # The groups to choose from stay on the street until someone leaves the
    # page with a few of them.
    nearby =
      if length(watches) < @a_few or socket.assigns.nearby != [], do: nearby(user), else: []

    coming = Enum.flat_map(watches, & &1.group.coming_huddlz)
    days = coming |> Enum.map(&day_of/1) |> Enum.uniq() |> Enum.sort(Date)
    watched_ids = Enum.map(watches, & &1.group_id)
    drawn = coming ++ for(%{next_huddl: %{} = next} <- nearby, do: next)

    socket
    |> assign(watches: watches, nearby: nearby, days: days)
    |> assign_new(:settled, fn -> watched_ids end)
    |> update(:day, &if(&1 in days, do: &1))
    |> follow_groups(watched_ids ++ Enum.map(nearby, & &1.id), [:details, :members, :huddlz])
    |> wake_at(starts_and_ends(drawn) ++ Enum.map(drawn, &end_of_day(&1.time_zone)))
  end

  defp nearby(%{home_latitude: lat, home_longitude: lng} = user)
       when is_float(lat) and is_float(lng),
       do: Communities.groups_worth_watching!(lat, lng, actor: user, load: @next_huddl)

  defp nearby(_user), do: []

  defp soonest(%{next_huddl: nil} = group), do: {1, 0, to_string(group.name)}

  defp soonest(%{next_huddl: next} = group),
    do: {0, DateTime.to_unix(next.starts_at), to_string(group.name)}

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :topic, topic(assigns))

    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      unread_notification_count={@unread_notification_count}
      sidebar_owned_groups={@sidebar_owned_groups}
      active="watch"
    >
      <.page_head title="Neighborhood watch">
        See what groups have coming up before you join. They don't know you're watching.
      </.page_head>

      <section id="neighborhood" class="hood" aria-labelledby="hood-title">
        <%!-- The city field speaks for itself. --%>
        <div class="hood-say" aria-live={@topic.about != :city && "polite"}>
          <.say {@topic} user={@current_user} />
        </div>
        <.street
          watches={@watches}
          nearby={if @topic.about == :city, do: [], else: @nearby}
          asking?={@topic.about == :city}
          day={@day}
          moved_in={@moved_in}
          settled={@settled}
        />
        <div :if={@watches != []} class="hood-foot">
          <p>
            {if @day,
              do: "Lights on means they meet that day.",
              else: "Lights on means something's coming up."}
            <span :if={@days != [] and is_nil(@day)}>Pick a day to see which of your groups meet.</span>
          </p>
          <div :if={@days != []} class="hood-days" role="group" aria-label="Who's meeting on a day">
            <button type="button" phx-click="pick_day" aria-pressed={to_string(is_nil(@day))}>
              Any day
            </button>
            <button
              :for={day <- @days}
              type="button"
              phx-click="pick_day"
              phx-value-day={day}
              aria-pressed={to_string(day == @day)}
            >
              {Calendar.strftime(day, "%a, %b %-d")}
            </button>
          </div>
        </div>
      </section>

      <%!-- Takes the keyboard focus when a row goes away. --%>
      <div id="watches" tabindex="-1">
        <.good_to_know :if={@watches == []} />
        <div :if={@watches != []} class="panel row-list">
          <.watched_group
            :for={watch <- @watches}
            :if={is_nil(@day) or on(plans(watch.group), @day) != []}
            watch={watch}
            group={watch.group}
            day={@day}
          />
        </div>
      </div>
    </Layouts.app>
    """
  end

  # ─── The words over the street ────────────────────────────────────────

  defp topic(%{watches: [], asking?: true}), do: %{about: :city}
  defp topic(%{watches: [], current_user: %{home_latitude: nil}}), do: %{about: :city}
  defp topic(%{watches: [], nearby: []}), do: %{about: :nobody_near}
  defp topic(%{watches: []}), do: %{about: :choices}

  defp topic(%{watches: watches, day: day}) when not is_nil(day),
    do: %{about: :day, day: day, plans: watches |> plans() |> on(day)}

  defp topic(%{watches: watches, moved_in: moved_in}) do
    case {Enum.find(watches, &(&1.group_id == moved_in)), plans(watches)} do
      {%{group: group}, _plans} -> %{about: :moved_in, group: group}
      {nil, [next | _later]} -> %{about: :next, plans: [next]}
      {nil, []} -> %{about: :quiet}
    end
  end

  attr :about, :atom, required: true
  attr :user, :map, required: true
  attr :day, Date, default: nil
  attr :plans, :list, default: []
  attr :group, :map, default: nil

  defp say(%{about: :city} = assigns) do
    ~H"""
    <h2 id="hood-title" tabindex="-1">Where's your neighborhood?</h2>
    <p>
      Tell us your city and we'll show you groups that meet nearby. We'll save it to your profile, so Discover starts there too.
    </p>
    <div id="hood-city" class="hood-city" phx-remove={JS.focus(to: "#hood-title")}>
      <.live_component
        module={HuddlzWeb.Live.LocationAutocomplete}
        id="location-autocomplete"
        variant={:filter_pill}
        placeholder="Your city"
      />
      <.button :if={@user.home_latitude} phx-click="change_city">Cancel</.button>
    </div>
    """
  end

  defp say(%{about: :nobody_near} = assigns) do
    ~H"""
    <h2 id="hood-title" tabindex="-1">Nobody near {city(@user)} yet.</h2>
    <p>You can watch a group from anywhere, or start one here yourself.</p>
    <div class="hood-actions">
      <.button variant={:primary} navigate={~p"/discover?scope=groups&cleared=1"}>
        Browse groups
      </.button>
      <.button navigate={~p"/groups/new"}>Create a group</.button>
      <.button phx-click={change_city()}>Change city</.button>
    </div>
    """
  end

  defp say(%{about: :choices} = assigns) do
    ~H"""
    <h2 id="hood-title" tabindex="-1">Who are you curious about?</h2>
    <p>
      These groups are near {city(@user)}. Tap Watch and one moves in.
      <button type="button" phx-click={change_city()}>Change city</button>
    </p>
    """
  end

  defp say(%{about: :moved_in} = assigns) do
    ~H"""
    <h2 id="hood-title" tabindex="-1">{@group.name} moved in.</h2>
    <p :if={@group.next_huddl}>
      The lights are on because something's coming up:
      <.plan_link huddl={@group.next_huddl} group={@group} />, {starts(@group.next_huddl)}.
    </p>
    <p :if={!@group.next_huddl}>
      It's dark because nothing public is planned yet. The lights come on when that changes.
    </p>
    """
  end

  defp say(%{about: :day} = assigns) do
    ~H"""
    <h2 id="hood-title" tabindex="-1">{Calendar.strftime(@day, "%A, %B %-d")}</h2>
    <p :for={huddl <- @plans}>
      <.plan_link huddl={huddl} group={huddl.group} />
      with {huddl.group.name}, {HuddlSchedule.start_time(huddl)}. {going(huddl)}.
    </p>
    """
  end

  defp say(%{about: :next, plans: [next]} = assigns) do
    assigns = assign(assigns, :next, next)

    ~H"""
    <h2 id="hood-title" tabindex="-1">
      {if @next.status == :in_progress, do: "Happening now", else: "Next up"}:
      <.plan_link
        huddl={@next}
        group={@next.group}
      />
    </h2>
    <p>{starts(@next)} with {@next.group.name}. {going(@next)}.</p>
    """
  end

  defp say(%{about: :quiet} = assigns) do
    ~H"""
    <h2 id="hood-title" tabindex="-1">It's quiet right now.</h2>
    <p>None of the groups you're watching have anything public planned.</p>
    """
  end

  attr :huddl, :map, required: true
  attr :group, :map, required: true

  defp plan_link(assigns) do
    ~H"""
    <.link navigate={~p"/groups/#{@group.slug}/huddlz/#{@huddl.id}"}>{@huddl.title}</.link>
    """
  end

  defp change_city, do: JS.focus(to: "#hood-title") |> JS.push("change_city")

  # ─── The street ───────────────────────────────────────────────────────

  attr :watches, :list, required: true
  attr :nearby, :list, required: true
  attr :asking?, :boolean, required: true, doc: "nobody knows yet who lives here"
  attr :day, :any, required: true, doc: "the date picked, or nil for any day"
  attr :moved_in, :any, required: true, doc: "the id of the group just watched, if any"
  attr :settled, :list, required: true, doc: "the ids of the groups already watched on arrival"

  # Those already watched come first. One watched from here moves in where it
  # stands, in front of the person who picked it.
  defp street(%{watches: watches, nearby: nearby, settled: settled} = assigns) do
    watched = Map.new(watches, &{&1.group_id, &1.group})
    nearby = Enum.reject(nearby, &(is_map_key(watched, &1.id) and &1.id in settled))
    nearby_ids = Enum.map(nearby, & &1.id)

    assigns =
      assign(assigns,
        houses:
          for(%{group: group} <- watches, group.id not in nearby_ids, do: {group, true}) ++
            Enum.map(nearby, &{watched[&1.id] || &1, is_map_key(watched, &1.id)})
      )

    ~H"""
    <div class="hood-street">
      <div class={["hood-track", @houses == [] && !@asking? && "is-bare"]}>
        <.lot
          :for={{group, watched?} <- @houses}
          group={group}
          watched?={watched?}
          day={@day}
          new?={group.id == @moved_in}
        />
        <.link :if={@houses != []} navigate={~p"/discover?scope=groups"} class="lot">
          <.empty_lot sign="+" />
          <span class="lot-plate"><b>Room for one more</b> Browse groups</span>
        </.link>
        <div :for={n <- 1..5} :if={@houses == []} class="lot is-plan">
          <.house :if={@asking?} group={%{id: n, name: "?"}} />
          <.empty_lot :if={!@asking?} />
        </div>
      </div>
    </div>
    """
  end

  attr :group, :map, required: true
  attr :watched?, :boolean, required: true
  attr :day, :any, required: true, doc: "the date picked, or nil for any day"
  attr :new?, :boolean, required: true

  defp lot(%{watched?: true, group: group, day: day} = assigns) do
    plans = plans(group)
    out = Enum.find(plans, &(day_of(&1) == (day || today(&1.time_zone))))
    lit? = if day, do: out != nil, else: plans != []
    assigns = assign(assigns, out: out, lit?: lit?, asleep: doing(group) == "Gone quiet")

    ~H"""
    <a
      id={"house-#{@group.id}"}
      href={(@lit? or is_nil(@day)) && "#watching-#{@group.id}"}
      class={["lot", @new? && "is-new"]}
    >
      <span :if={@out} class="lot-bubble">{@out.rsvp_count} going</span>
      <.house
        group={@group}
        lit?={@lit?}
        people={if @out, do: @out.rsvp_count, else: 0}
        you?={@out != nil and @out.attendance_state == "confirmed"}
        asleep={@asleep}
      />
      <.plate group={@group} plan={@out || @group.next_huddl} day={@day} />
    </a>
    """
  end

  defp lot(assigns) do
    ~H"""
    <div id={"house-#{@group.id}"} class="lot is-plan">
      <.house group={@group} />
      <.plate group={@group} plan={@group.next_huddl} day={@day} link />
      <.button
        class="lot-watch"
        phx-click={JS.focus(to: "#hood-title") |> JS.push("watch_group")}
        phx-value-id={@group.id}
        aria-label={"Watch #{@group.name}"}
      >
        Watch
      </.button>
    </div>
    """
  end

  attr :group, :map, required: true
  attr :plan, :map, required: true
  attr :day, :any, required: true, doc: "the date picked, or nil for any day"
  attr :link, :boolean, default: false

  defp plate(assigns) do
    ~H"""
    <span class="lot-plate">
      <b :if={!@link}>{@group.name}</b>
      <.link :if={@link} navigate={~p"/groups/#{@group.slug}"}>{@group.name}</.link>
      <span :if={@plan}>{day_name(@plan)}: {@plan.title}</span>
      <span :if={!@plan}>Nothing public planned</span>
      <strong :if={@plan && @day in [nil, day_of(@plan)] && yours(@plan)}>{yours(@plan)}</strong>
    </span>
    """
  end

  # ─── Under the street ─────────────────────────────────────────────────

  defp good_to_know(assigns) do
    ~H"""
    <ul class="panel hood-facts">
      <li>
        <.icon name="hero-eye-slash" class="size-6" />
        <b>Only you know</b> Groups aren't told who is watching them.
      </li>
      <li>
        <.icon name="hero-envelope" class="size-6" />
        <b>No extra email</b> Watching a group never sends you anything.
      </li>
      <li>
        <.icon name="hero-calendar" class="size-6" />
        <b>You can still go</b> RSVP to a huddl any time, without joining the group.
      </li>
    </ul>
    <div class="panel hood-known">
      <div>
        <h2>Already have a group in mind?</h2>
        <p>Open its page and choose Watch, under Join group.</p>
      </div>
      <.button navigate={~p"/discover?scope=groups"}>Browse groups</.button>
    </div>
    """
  end

  attr :watch, :map, required: true
  attr :group, :map, required: true
  attr :day, :any, required: true, doc: "the date picked, or nil for any day"

  defp watched_group(%{group: group, day: day} = assigns) do
    {shown, more} = group |> plans() |> on(day) |> Enum.split(@plans_shown)

    assigns =
      assign(assigns, plans: shown, more: length(more), last: List.first(group.recent_huddlz))

    ~H"""
    <article id={"watching-#{@group.id}"} class="row watch-row">
      <.group_cover id={"watching-cover-#{@group.id}"} group={@group} variant={:thumb} />
      <div class="watch-copy">
        <h2 class="row-title">
          <.link navigate={~p"/groups/#{@group.slug}"}>{@group.name}</.link>
        </h2>
        <ul :if={@plans != []} class="watch-plans" aria-label="Coming up">
          <li :for={huddl <- @plans}>
            <.plan_link huddl={huddl} group={@group} />
            <.pill
              :if={yours(huddl)}
              variant={if huddl.attendance_state == "confirmed", do: :sun, else: :warn}
            >
              {yours(huddl)}
            </.pill>
            <span>
              {if huddl.status == :in_progress, do: "Happening now", else: starts(huddl)} · {huddl.rsvp_count} going
            </span>
          </li>
          <li :if={@more > 0}>
            <.link navigate={~p"/groups/#{@group.slug}"}>{@more} more in the next 4 weeks</.link>
          </li>
        </ul>
        <p :if={@plans == []}>
          <strong>Nothing public planned right now.</strong>
          <span :if={@last}>The last huddl was {HuddlSchedule.short_date(@last)}.</span>
        </p>
        <p class="watch-past">{doing(@group)}. {lately(@group.recent_huddlz)}</p>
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

  # ─── What's coming up ─────────────────────────────────────────────────

  # What a group has on in the next 4 weeks, or the next thing after that.
  defp plans(%{coming_huddlz: [], next_huddl: next}), do: List.wrap(next)
  defp plans(%{coming_huddlz: coming}), do: coming

  # The same for every watched group, each huddl with its group, soonest first.
  defp plans(watches) when is_list(watches) do
    watches
    |> Enum.flat_map(fn %{group: group} -> Enum.map(plans(group), &%{&1 | group: group}) end)
    |> Enum.sort_by(& &1.starts_at, DateTime)
  end

  # Only the ones on the day picked, if a day is picked.
  defp on(plans, nil), do: plans
  defp on(plans, day), do: Enum.filter(plans, &(day_of(&1) == day))

  defp day_of(huddl), do: huddl |> HuddlSchedule.local_starts_at() |> DateTime.to_date()

  defp starts(huddl), do: "#{day_name(huddl)} at #{HuddlSchedule.start_time(huddl)}"

  defp day_name(huddl) do
    day = day_of(huddl)

    case Date.diff(day, today(huddl.time_zone)) do
      0 -> "Today"
      1 -> "Tomorrow"
      _ -> Calendar.strftime(day, "%a, %b %-d")
    end
  end

  # Who is going, the person looking included.
  defp going(%{attendance_state: "confirmed", rsvp_count: 1}), do: "You're going"

  defp going(%{attendance_state: "confirmed", rsvp_count: count}),
    do: ngettext("You and 1 other are going", "You and %{count} others are going", count - 1)

  defp going(%{attendance_state: "waitlisted", rsvp_count: count}),
    do: "#{count} going. You're on the waitlist"

  defp going(%{rsvp_count: count}), do: "#{count} going"

  defp yours(%{attendance_state: "confirmed"}), do: "You're going"
  defp yours(%{attendance_state: "waitlisted"}), do: "You're on the waitlist"
  defp yours(_huddl), do: nil

  defp city(%{home_location: place}), do: place |> String.split(",") |> hd()

  # ─── How it has been doing ────────────────────────────────────────────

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
end
