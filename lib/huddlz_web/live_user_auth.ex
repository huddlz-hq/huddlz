defmodule HuddlzWeb.LiveUserAuth do
  @moduledoc """
  Helpers for authenticating users in LiveViews.
  """

  import Phoenix.Component
  use HuddlzWeb, :verified_routes

  alias Huddlz.Accounts.AccessEvents
  alias Huddlz.Accounts.ActiveDays
  alias Huddlz.Accounts.Checks.ConfirmedActor
  alias Huddlz.Accounts.ConfirmationDestination
  alias Huddlz.Accounts.SuspensionEvents
  alias Huddlz.Accounts.User
  alias Huddlz.Communities.MembershipEvents
  alias Huddlz.Notifications
  alias HuddlzWeb.AuthReturnTo
  alias HuddlzWeb.BrowserSession

  def on_mount(:browser_identity, _params, session, socket) do
    {:cont, assign_impersonation(socket, session)}
  end

  def on_mount(:live_user_required, params, _session, socket) do
    if socket.assigns[:current_user] do
      {:cont, socket}
    else
      {:halt, redirect_to_sign_in(socket, params)}
    end
  end

  def on_mount(:confirmed_user_required, params, _session, socket) do
    if ConfirmedActor.confirmed?(socket.assigns[:current_user]) do
      {:cont, guard_participation(socket, :all)}
    else
      slug = params["group_slug"] || params["slug"]

      if slug,
        do:
          ConfirmationDestination.remember(
            socket.assigns[:current_user],
            ~p"/groups/#{slug}"
          )

      {:halt,
       socket
       |> Phoenix.LiveView.put_flash(
         :error,
         "Confirm your email before organizing. Check your inbox or junk mail, or resend below."
       )
       |> Phoenix.LiveView.redirect(to: ~p"/profile")}
    end
  end

  def on_mount({:participation, events}, _params, _session, socket) do
    {:cont, guard_participation(socket, events)}
  end

  def on_mount(:live_no_user, _params, _session, socket) do
    if socket.assigns[:current_user] do
      {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/")}
    else
      {:cont, socket}
    end
  end

  def on_mount(:redirect_to_me_if_authenticated, _params, _session, socket) do
    if socket.assigns[:current_user] do
      {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/agenda")}
    else
      {:cont, socket}
    end
  end

  # Gate a LiveView on admin-only access. The "is this user an admin?" rule
  # lives on the User resource (`User.admin?/1` + the `:is_admin` calculation),
  # so this hook stays in sync with the policy bypass that uses the same role
  # check on every Ash action.
  #
  # Those policies read the role off the actor they are handed, and an open
  # page hands them the account it loaded when it mounted. So once mounted,
  # the page asks the database again before each thing an administrator does.
  def on_mount(:admin_required, params, _session, socket) do
    case socket.assigns[:current_user] do
      nil ->
        {:halt, redirect_to_sign_in(socket, params)}

      user ->
        if User.admin?(user),
          do: {:cont, guard_admin(socket)},
          else: {:halt, refuse_admin(socket)}
    end
  end

  def on_mount(:load_user_details, _params, _session, socket) do
    reject_suspended(socket, fn -> {:cont, maybe_load_user_details(socket)} end)
  end

  # Pair with `<Layouts.app>` in the LiveView template. Assigns
  # `is-signed-out` when there's no actor so the body switches from the
  # sidebar grid to the single-column shell rendered by `Layouts.app`
  # in chromeless mode.
  #
  # Also loads the user details the sidebar reads (profile picture URL, home
  # location) plus the groups the user organizes, which appear as `sb-org-row`
  # entries in the sidebar.
  def on_mount(:app, params, session, socket) do
    reject_suspended(socket, fn -> mount_app(params, session, socket) end)
  end

  # `:browser_identity` and then `:app`, for a route that can take only one
  # hook from this module.
  # A signed-out visitor gets the first step alone, as this route always
  # gave them: there is no access to follow, and `:app` would restyle the page.
  def on_mount(:identified_app, params, session, socket) do
    case assign_impersonation(socket, session) do
      %{assigns: %{current_user: %User{}}} = socket -> on_mount(:app, params, session, socket)
      socket -> {:cont, socket}
    end
  end

  defp redirect_to_sign_in(socket, params) do
    return_to = AuthReturnTo.for_live_view(socket, params)
    Phoenix.LiveView.redirect(socket, to: AuthReturnTo.path(~p"/sign-in", return_to))
  end

  # What a page sends by itself, as someone comes and goes.
  @unprompted ~w(read_chat leave_chat)

  # An error is about the last thing someone did. The next thing they do
  # replaces it, so it never sits beside the news that all went well. Filling
  # in a form (which names its `_target`) isn't that: they may be fixing it.
  defp drop_old_errors(socket) do
    Phoenix.LiveView.attach_hook(socket, :drop_old_errors, :handle_event, fn
      event, _params, socket when event in @unprompted -> {:cont, socket}
      _event, %{"_target" => _field}, socket -> {:cont, socket}
      _event, _params, socket -> {:cont, Phoenix.LiveView.clear_flash(socket, :error)}
    end)
  end

  # Listening comes first, and what was loaded is checked once the page is
  # listening: the account was read from the session a moment before, and a
  # change that committed in between would otherwise never be heard.
  defp mount_app(params, session, socket) do
    socket = watch_for_access_change(socket)

    case as_it_stands(socket, session) do
      {:ok, socket} ->
        reject_suspended(socket, fn ->
          {:cont, session |> load_app(socket) |> drop_old_errors()}
        end)

      :session_ended ->
        to = AuthReturnTo.for_live_view(socket, params) || ~p"/"
        {:halt, Phoenix.LiveView.redirect(socket, to: to)}
    end
  end

  defp load_app(session, socket) do
    body_class = if socket.assigns[:current_user], do: "", else: "is-signed-out"

    socket
    |> maybe_load_user_details()
    |> note_hidden_reminder(session)
    |> mark_active()
    |> assign(:body_class, body_class)
    |> assign_new(:sidebar_owned_groups, fn -> load_sidebar_owned_groups(socket) end)
    |> assign_new(:unread_notification_count, fn -> load_unread_notification_count(socket) end)
    |> follow_account()
    |> Phoenix.LiveView.attach_hook(:auth_return_to, :handle_params, fn _params, uri, socket ->
      {:cont, assign(socket, :auth_return_to, AuthReturnTo.from_uri(uri))}
    end)
  end

  # A token identifies an account; it does not freeze its standing. A page
  # mounted by a suspended account is sent away signed out, and a page that
  # is open when the suspension lands hears about it and leaves too.
  defp reject_suspended(socket, continue) do
    if User.suspended?(socket.assigns[:current_user]) do
      {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/account-suspended?signed_out=1")}
    else
      continue.()
    end
  end

  # A page authorizes as it mounts. When the person's access changes while it
  # is open, the page visits itself again: a fresh mount verifies the session,
  # reloads the account and lets the page's own rules decide. Someone still
  # allowed stays where they were; anyone else lands where a new visit would.
  #
  # The page is sent there from here, at once, whatever the browser does. An
  # address reaches the server without its fragment, so the browser is told a
  # visit is coming and keeps the fragment and keyboard focus itself
  # (`assets/js/page_revisit.mjs`).
  defp watch_for_access_change(%{assigns: %{current_user: %User{id: user_id}}} = socket) do
    if Phoenix.LiveView.connected?(socket) do
      :ok = AccessEvents.subscribe(user_id)
      # A suspension is heard the same way, and checked the same way after.
      :ok = SuspensionEvents.subscribe(user_id)
    end

    socket
  end

  defp watch_for_access_change(socket), do: socket

  @doc "Revisit the current address so its mount can apply the current access rules."
  def revisit(socket) do
    to = socket.assigns[:auth_return_to] || ~p"/"

    socket
    |> Phoenix.LiveView.push_event("revisit", %{})
    |> Phoenix.LiveView.push_navigate(to: to, replace: true)
  end

  # The account as it stands once the page is listening. A session whose
  # token no longer verifies (a new password, or a sign-out everywhere) has
  # ended, and the page is sent to its own address for a fresh request to
  # decide. Otherwise the mount carries on, in place, with the role and
  # standing the database has now: whatever comes after decides on those, and
  # the page keeps its address, fragment included.
  defp as_it_stands(%{assigns: %{current_user: %User{id: id} = loaded}} = socket, session) do
    if Phoenix.LiveView.connected?(socket) do
      with {:ok, _claims, _resource} <- verify(session["user_token"]),
           {:ok, %User{} = now} <- Ash.get(User, id, authorize?: false) do
        {:ok, assign(socket, :current_user, with_standing(loaded, now))}
      else
        _ended -> :session_ended
      end
    else
      {:ok, socket}
    end
  end

  defp as_it_stands(socket, _session), do: {:ok, socket}

  defp with_standing(%User{} = loaded, %User{} = now) do
    %{
      loaded
      | role: now.role,
        suspended_at: now.suspended_at,
        suspension_reason: now.suspension_reason,
        suspended_by_id: now.suspended_by_id
    }
  end

  defp verify(token) when is_binary(token), do: AshAuthentication.Jwt.verify(token, User)
  defp verify(_token), do: :error

  # Only an open page can outlive the role it mounted with; the first render
  # has just read the account. It also hears `{:account_changed, id}` and
  # `{:report_changed, id}`, which every admin page shows or counts.
  defp guard_admin(socket) do
    if Phoenix.LiveView.connected?(socket) do
      for topic <- ["user:all", "account_report:all"],
          do: :ok = Phoenix.PubSub.subscribe(Huddlz.PubSub, topic)

      socket
      |> Phoenix.LiveView.attach_hook(:admin_guard, :handle_event, fn _event, _params, socket ->
        require_current_admin(socket)
      end)
      |> Phoenix.LiveView.attach_hook(:admin_guard, :handle_params, fn _params, _uri, socket ->
        require_current_admin(socket)
      end)
    else
      socket
    end
  end

  defp require_current_admin(%{assigns: %{current_user: %User{id: id}}} = socket) do
    case Ash.get(User, id, authorize?: false) do
      {:ok, %User{role: :admin}} -> {:cont, socket}
      _ -> {:halt, refuse_admin(socket)}
    end
  end

  # UI recovery for stale pages. Resource policies independently enforce the
  # same requirement for every caller, including requests without a browser.
  defp guard_participation(socket, events) do
    Phoenix.LiveView.attach_hook(socket, :participation, :handle_event, fn event,
                                                                           _params,
                                                                           socket ->
      if (events == :all or event in events) and
           not ConfirmedActor.confirmed?(socket.assigns[:current_user]) do
        require_confirmation(socket)
      else
        {:cont, socket}
      end
    end)
  end

  defp require_confirmation(socket) do
    destination = participation_destination(socket)
    user = socket.assigns[:current_user]

    if user,
      do:
        ConfirmationDestination.remember(
          %{user | confirmed_at: nil},
          destination
        )

    {:halt,
     socket
     |> Phoenix.LiveView.put_flash(
       :error,
       "Confirm your email before participating. Check your inbox or junk mail, or resend from your profile."
     )
     |> Phoenix.LiveView.push_navigate(to: destination || ~p"/profile")}
  end

  defp participation_destination(%{assigns: %{huddl: %{id: id, group: %{slug: slug}}}}),
    do: ~p"/groups/#{slug}/huddlz/#{id}"

  defp participation_destination(%{assigns: %{invitation: %{id: id}}}),
    do: ~p"/invitations/#{id}"

  defp participation_destination(%{assigns: %{group: %{slug: slug}}}),
    do: ~p"/groups/#{slug}"

  defp participation_destination(_socket), do: nil

  # The signed browser session supplies attribution for both activity and PaperTrail.
  defp assign_impersonation(socket, session) do
    {user, record} = BrowserSession.resolve(socket.assigns[:current_user], session)

    if record && Phoenix.LiveView.connected?(socket) do
      admin_id = record.admin_id
      :ok = AccessEvents.subscribe(admin_id)
      :ok = SuspensionEvents.subscribe(admin_id)

      # A page left open makes no request, so it checks again when the day is up.
      day_ago = DateTime.add(DateTime.utc_now(), -1, :day)
      time_left = DateTime.diff(record.started_at, day_ago, :millisecond)
      Process.send_after(self(), {:access_changed, admin_id}, max(time_left + 1_000, 0))

      # A change between resolution and subscription must reach this mount too.
      {user, record} = BrowserSession.resolve(user, session)

      socket
      |> Phoenix.LiveView.attach_hook(:viewing_access, :handle_info, fn
        {signal, ^admin_id}, socket when signal in [:access_changed, :account_suspended] ->
          refresh_viewing(socket, session)

        # Their own groups are no part of the page they are viewing.
        {{:access_changed, _group_id}, ^admin_id}, socket ->
          {:halt, socket}

        _message, socket ->
          {:cont, socket}
      end)
      |> put_viewing(user, record)
    else
      put_viewing(socket, user, record)
    end
  end

  defp refresh_viewing(socket, session) do
    case BrowserSession.resolve(socket.assigns.current_user, session) do
      {nil, nil} -> {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/agenda")}
      _active -> {:halt, socket}
    end
  end

  defp put_viewing(socket, user, record) do
    socket
    |> assign(:current_user, user)
    |> assign(:impersonation, record)
  end

  # The confirmation reminder's X hides it for a day; the layout reads that
  # off the user, like the impersonation, so no LiveView passes it along.
  defp note_hidden_reminder(socket, %{"confirmation_reminder_hidden_at" => at}) do
    hidden? = System.system_time(:second) - at < 24 * 60 * 60

    update(socket, :current_user, fn
      %User{} = user -> Ash.Resource.put_metadata(user, :confirmation_reminder_hidden, hidden?)
      other -> other
    end)
  end

  defp note_hidden_reminder(socket, _session), do: socket

  # A page opened by navigation counts as using huddlz today, even on a
  # socket that connected yesterday. The page's own HTTP request already
  # counted, and a tab reconnecting after a blip is not a person coming
  # back, so only the first connected mount of a view records.
  defp mark_active(socket) do
    if first_mount?(socket) do
      ActiveDays.mark(socket.assigns[:current_user])
    end

    socket
  end

  @doc "Whether a view has just been opened, rather than asked for or reconnected."
  def first_mount?(socket) do
    Phoenix.LiveView.connected?(socket) and
      case Phoenix.LiveView.get_connect_params(socket) do
        %{"_mounts" => mounts} -> mounts == 0
        _ -> true
      end
  end

  defp set_theme(%{assigns: %{current_user: user}} = socket, theme) do
    user
    |> Ash.Changeset.for_update(:update_theme_preference, %{theme_preference: theme}, actor: user)
    |> Ash.update()
    |> case do
      {:ok, updated} ->
        put_theme(socket, updated.theme_preference)

      {:error, _changeset} ->
        Phoenix.LiveView.put_flash(socket, :error, "Could not save appearance")
    end
  end

  defp put_theme(%{assigns: %{current_user: user}} = socket, theme) do
    socket
    |> assign(:current_user, %{user | theme_preference: theme})
    |> Phoenix.LiveView.push_event("theme", %{theme: Atom.to_string(theme)})
  end

  defp maybe_load_user_details(%{assigns: %{current_user: user}} = socket)
       when not is_nil(user) do
    case Ash.load(
           user,
           [
             :current_profile_picture_url,
             :home_location,
             :home_latitude,
             :home_longitude,
             :is_admin
           ],
           actor: user
         ) do
      {:ok, loaded_user} -> assign(socket, :current_user, loaded_user)
      _ -> socket
    end
  end

  defp maybe_load_user_details(socket), do: socket

  defp refuse_admin(socket) do
    socket
    |> Phoenix.LiveView.put_flash(:error, "You don't have access to the admin area.")
    |> Phoenix.LiveView.redirect(to: ~p"/agenda")
  end

  def refresh_sidebar_groups(socket) do
    assign(socket, :sidebar_owned_groups, load_sidebar_owned_groups(socket))
  end

  defp load_sidebar_owned_groups(%{assigns: %{current_user: user}}) when not is_nil(user) do
    Huddlz.Communities.get_organizable_groups!(
      actor: user,
      load: [:member_count, :viewer_role],
      query: [sort: [name: :asc]]
    )
  end

  defp load_sidebar_owned_groups(_socket), do: []

  defp load_unread_notification_count(%{assigns: %{current_user: %User{} = user}}) do
    case Notifications.unread_count(user) do
      {:ok, count} -> count
      {:error, _reason} -> 0
    end
  end

  defp load_unread_notification_count(_socket), do: 0

  # Every page with the app chrome hears about its own account, and answers the
  # topbar's appearance menu, which lives in the layout.
  defp follow_account(%{assigns: %{current_user: %User{id: user_id} = user}} = socket) do
    if Phoenix.LiveView.connected?(socket) do
      :ok = Phoenix.PubSub.subscribe(Huddlz.PubSub, "user:#{user_id}")
      :ok = MembershipEvents.subscribe_to_user(user_id)
      :ok = Notifications.subscribe_to_unread_count(user)
    end

    socket
    |> Phoenix.LiveView.attach_hook(:account_news, :handle_info, fn
      {news, ^user_id}, socket -> hear(news, socket)
      _message, socket -> {:cont, socket}
    end)
    |> Phoenix.LiveView.attach_hook(:theme_menu, :handle_event, fn
      "set_theme", %{"theme" => theme}, socket -> {:halt, set_theme(socket, theme)}
      _event, _params, socket -> {:cont, socket}
    end)
  end

  defp follow_account(socket), do: socket

  @pages_about_accounts [
    HuddlzWeb.AdminLive,
    HuddlzWeb.AdminLive.Reports,
    HuddlzWeb.AdminLive.Users,
    HuddlzWeb.ProfileLive,
    HuddlzWeb.ProfileLive.Notifications
  ]

  # A link in an email works once, so visiting again would say it is used up.
  @pages_behind_links [HuddlzWeb.AuthLive.ConfirmEmail, HuddlzWeb.EmailChangeLive]

  defp hear(:access_changed, socket), do: {:halt, revisit(socket)}

  # A visit starts the page over, and what someone was writing goes with it.
  # A page about something else keeps going, and only its sidebar follows.
  defp hear({:access_changed, group_id}, socket) do
    if about_something_else?(socket, group_id),
      do: {:halt, refresh_sidebar_groups(socket)},
      else: {:halt, revisit(socket)}
  end

  defp hear(:account_suspended, socket),
    do: {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/account-suspended?signed_out=1")}

  # Changed from another tab, or by a link in an email. Loading the details
  # reads the whole account again. An address confirmed just now opens up what
  # other pages kept closed, so they visit themselves again.
  defp hear(:account_changed, %{view: view, assigns: %{current_user: before}} = socket) do
    socket = maybe_load_user_details(socket)
    user = socket.assigns.current_user
    confirmed? = is_nil(before.confirmed_at) and not is_nil(user.confirmed_at)

    if confirmed? and view not in (@pages_about_accounts ++ @pages_behind_links),
      do: {:halt, revisit(socket)},
      else: socket |> put_theme(user.theme_preference) |> pass_on(@pages_about_accounts)
  end

  defp hear(:api_keys_changed, socket), do: pass_on(socket, [HuddlzWeb.ProfileLive.ApiKeys])

  defp hear(:notification_unread_count_changed, socket) do
    socket
    |> assign(:unread_notification_count, load_unread_notification_count(socket))
    |> pass_on([HuddlzWeb.NotificationsLive])
  end

  defp hear(:organizer_access_changed, socket) do
    socket
    |> refresh_sidebar_groups()
    |> pass_on([HuddlzWeb.CalendarLive, HuddlzWeb.GroupsLive, HuddlzWeb.OrganizeLive])
  end

  defp hear(_news, socket), do: {:cont, socket}

  @pages_without_groups [
    HuddlzWeb.GroupLive.New,
    HuddlzWeb.ProfileLive,
    HuddlzWeb.ProfileLive.ApiKeys,
    HuddlzWeb.ProfileLive.Notifications
  ]

  defp about_something_else?(%{assigns: %{group: %{id: id}}}, group_id), do: id != group_id
  defp about_something_else?(%{assigns: %{huddl: %{group_id: id}}}, group_id), do: id != group_id
  defp about_something_else?(%{view: view}, _group_id), do: view in @pages_without_groups

  # Few pages show more of the news than the topbar and sidebar around them.
  defp pass_on(%{view: view} = socket, pages),
    do: {if(view in pages, do: :cont, else: :halt), socket}
end
