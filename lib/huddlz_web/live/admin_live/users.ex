defmodule HuddlzWeb.AdminLive.Users do
  @moduledoc """
  Account administration at `/admin/users`: everyone with an account as a
  roster, one menu per person (view as, administrator role, suspension),
  and the Suspended view, which is the review queue for suspensions with
  the restoration control.
  """
  use HuddlzWeb, :live_view

  import HuddlzWeb.AdminLive.AccountActionDialog
  import HuddlzWeb.Live.Helpers.ParamHelpers

  alias Huddlz.Accounts
  alias Huddlz.Accounts.User
  alias Huddlz.Admin
  alias HuddlzWeb.Layouts

  @page_size 50

  # `:app` first: it reads the role as it stands once the page is listening,
  # so the admin gate decides on the current role, not the one just loaded.
  on_mount {HuddlzWeb.LiveUserAuth, :app}
  on_mount {HuddlzWeb.LiveUserAuth, :admin_required}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Users")
     |> assign(:action, nil)
     |> assign(:review, nil)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    scope = if params["scope"] == "suspended", do: :suspended, else: :accounts
    query = String.trim(params["q"] || "")

    {:noreply,
     socket
     |> assign(:scope, scope)
     |> assign(:search_query, query)
     |> assign(:page, parse_page(params["page"]))
     |> assign(:review, nil)
     |> load_people()}
  end

  @impl true
  def handle_event("search", %{"query" => query}, socket) do
    {:noreply, push_patch(socket, to: users_path(socket.assigns.scope, String.trim(query)))}
  end

  def handle_event("clear_search", _params, socket) do
    {:noreply, push_patch(socket, to: users_path(socket.assigns.scope, ""))}
  end

  def handle_event("review", %{"id" => id}, socket) do
    review =
      if socket.assigns.review && socket.assigns.review.user.id == id,
        do: nil,
        else: Admin.review_account!(id, actor: socket.assigns.current_user)

    {:noreply, assign(socket, :review, review)}
  end

  def handle_event("collapse_review", _params, socket) do
    {:noreply, assign(socket, :review, nil)}
  end

  def handle_event("open_action", %{"id" => id, "action" => action}, socket) do
    actor = socket.assigns.current_user

    case Accounts.get_user(id, actor: actor) do
      {:ok, user} -> {:noreply, assign(socket, :action, build_action(action, user, actor))}
      _ -> {:noreply, put_flash(socket, :error, "User not found")}
    end
  end

  def handle_event("cancel_action", _params, socket) do
    {:noreply, assign(socket, :action, nil)}
  end

  def handle_event("validate_action", %{"form" => params}, socket) do
    {:noreply, update(socket, :action, &validate_action(&1, params))}
  end

  def handle_event("confirm_action", _params, %{assigns: %{action: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("confirm_action", params, socket),
    do: {:noreply, confirm(socket.assigns.action, params["form"] || %{}, socket)}

  @impl true
  def handle_info({news, _id}, socket) when news in [:account_changed, :report_changed],
    do: {:noreply, socket |> load_people() |> refresh_review()}

  defp refresh_review(%{assigns: %{review: nil}} = socket), do: socket

  defp refresh_review(%{assigns: %{review: %{user: user}, current_user: actor}} = socket) do
    case Admin.review_account(user.id, actor: actor) do
      {:ok, review} -> assign(socket, :review, review)
      {:error, _gone} -> assign(socket, :review, nil)
    end
  end

  # ── actions ─────────────────────────────────────────────────────────

  defp build_action("suspend", user, actor), do: account_action(:suspend, user, actor)
  defp build_action("restore", user, actor), do: account_action(:restore, user, actor)
  defp build_action("make_admin", user, _actor), do: %{type: :make_admin, user: user, form: nil}

  defp build_action("remove_admin", user, _actor),
    do: %{type: :remove_admin, user: user, form: nil}

  defp confirm(%{type: :make_admin, user: user}, _params, socket),
    do: change_role(user, :admin, socket)

  defp confirm(%{type: :remove_admin, user: user}, _params, socket),
    do: change_role(user, :user, socket)

  defp confirm(%{form: form} = action, params, socket) do
    case AshPhoenix.Form.submit(form, params: params) do
      {:ok, user} ->
        socket
        |> assign(action: nil, review: nil)
        |> put_flash(:info, outcome(action.type, user))
        |> load_people()

      {:error, form} ->
        assign(socket, :action, %{action | form: form})
    end
  end

  defp change_role(user, role, socket) do
    socket = assign(socket, :action, nil)

    case Accounts.update_role(user, role, actor: socket.assigns.current_user) do
      {:ok, _user} ->
        socket |> put_flash(:info, "Role updated.") |> load_people()

      {:error, _reason} ->
        put_flash(socket, :error, "We couldn't change that role. Please try again.")
    end
  end

  defp outcome(:suspend, user), do: "#{user.display_name} is suspended"
  defp outcome(:restore, user), do: "#{user.display_name} is restored"

  # ── data ────────────────────────────────────────────────────────────

  defp load_people(%{assigns: %{scope: scope, search_query: query, page: page}} = socket) do
    actor = socket.assigns.current_user

    %{results: people, count: count} =
      Accounts.search_users!(query, %{suspended: scope == :suspended},
        actor: actor,
        load: [:current_profile_picture_url, :is_admin, :suspended_by],
        query: [sort: sort(scope)],
        page: [limit: @page_size, offset: (page - 1) * @page_size, count: true]
      )

    case page_info(count, page, @page_size) do
      # Past the end: an old address, or the last page just emptied.
      %{total_pages: last} when page > last ->
        socket |> assign(:page, last) |> load_people()

      page_info ->
        {admins, others} = Enum.split_with(people, &User.admin?/1)

        socket
        |> assign(people: people, admins: admins, others: others, page_info: page_info)
        |> assign(:admin_count, count_admins(query, actor))
        |> assign(:active_count, Accounts.count_users!(query, false, actor: actor))
        |> assign(:suspended_count, Accounts.count_users!(query, true, actor: actor))
        |> assign(:open_report_count, Accounts.count_account_reports!(false, actor: actor))
    end
  end

  defp sort(:accounts), do: [is_admin: :desc, display_name: :asc]
  defp sort(:suspended), do: [suspended_at: :desc]

  defp count_admins(query, actor) do
    Accounts.search_users!(query,
      actor: actor,
      query: [filter: [is_admin: true]],
      page: [limit: 1, count: true]
    ).count
  end

  defp users_path(scope, query, page \\ 1) do
    scope = if scope == :suspended, do: [scope: scope], else: []
    query = if query == "", do: [], else: [q: query]
    page = if page > 1, do: [page: page], else: []
    ~p"/admin/users?#{scope ++ query ++ page}"
  end

  # ── render ──────────────────────────────────────────────────────────

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      unread_notification_count={@unread_notification_count}
      sidebar_owned_groups={@sidebar_owned_groups}
      active="admin"
      active_admin_section={:users}
      open_report_count={@open_report_count}
    >
      <.page_head title="Users">
        Everyone with a huddlz account. Suspended accounts leave this list and every member list; review them under Suspended.
      </.page_head>

      <div class="admin-users-bar">
        <div class="chip-group">
          <.chip
            patch={users_path(:accounts, @search_query)}
            active={@scope == :accounts}
            count={@active_count}
          >
            Accounts
          </.chip>
          <.chip
            patch={users_path(:suspended, @search_query)}
            active={@scope == :suspended}
            count={@suspended_count}
          >
            Suspended
          </.chip>
        </div>
        <form phx-submit="search" class="admin-search">
          <input
            type="text"
            name="query"
            value={@search_query}
            placeholder="Search by name or email"
            aria-label="Search by name or email"
            class="form-input"
          />
          <button type="submit" class="btn-secondary">Search</button>
          <button
            :if={@search_query != ""}
            type="button"
            class="btn-secondary"
            phx-click="clear_search"
          >
            Clear
          </button>
        </form>
      </div>

      <div id="accounts-roster" class="panel roster scroll-mt-20">
        <%= if @scope == :accounts do %>
          <.roster_section
            :if={@admins != []}
            id="role-admins"
            heading="Administrators"
            people={@admins}
            count={@admin_count}
            current_user={@current_user}
          />
          <.roster_section
            id="role-people"
            heading="People"
            people={@others}
            count={@active_count - @admin_count}
            current_user={@current_user}
            empty="No accounts match."
          />
        <% else %>
          <section class="role-section" aria-labelledby="role-suspended-heading">
            <div class="role-section-head">
              <h3 id="role-suspended-heading">Suspended</h3>
              <span class="muted count">{@suspended_count}</span>
              <span class="muted role-section-hint">Most recent first · status and reason stay until restoration</span>
            </div>
            <div class="row-list">
              <p :if={@people == []} class="muted role-section-empty">Nobody is suspended.</p>
              <div
                :for={user <- @people}
                id={"user-#{user.id}"}
                class="row member-row"
              >
                <.person_mark user={user} />
                <div class="member-copy">
                  <div class="row-title">{user.display_name}</div>
                  <div class="meta">{suspension_meta(user)}</div>
                </div>
                <div class="account-row-actions">
                  <.button
                    id={"review-#{user.id}"}
                    phx-click="review"
                    phx-value-id={user.id}
                    aria-expanded={@review != nil && @review.user.id == user.id}
                  >
                    Review
                  </.button>
                  <.account_menu user={user} current_user={@current_user} scope={:suspended} />
                </div>
                <.review_card :if={@review && @review.user.id == user.id} review={@review} />
              </div>
            </div>
          </section>
        <% end %>
      </div>

      <.pagination
        :if={@page_info.total_pages > 1}
        current_page={@page_info.current_page}
        total_pages={@page_info.total_pages}
        page_path={&(users_path(@scope, @search_query, &1) <> "#accounts-roster")}
      />

      <.account_action_dialog :if={@action} action={@action} />
    </Layouts.app>
    """
  end

  attr :id, :string, required: true
  attr :heading, :string, required: true
  attr :people, :list, required: true
  attr :count, :integer, required: true, doc: "everyone in the section, on every page"
  attr :current_user, :map, required: true
  attr :empty, :string, default: nil

  defp roster_section(assigns) do
    ~H"""
    <section class="role-section" aria-labelledby={"#{@id}-heading"}>
      <div class="role-section-head">
        <h3 id={"#{@id}-heading"}>{@heading}</h3>
        <span class="muted count">{@count}</span>
      </div>
      <div class="row-list">
        <p :if={@people == [] and @empty} class="muted role-section-empty">{@empty}</p>
        <div :for={user <- @people} id={"user-#{user.id}"} class="row member-row">
          <.person_mark user={user} />
          <div class="member-copy">
            <div class="row-title">
              {user.display_name}
              <.pill :if={User.admin?(user)} variant={:violet}>Admin</.pill>
              <.pill :if={user.id == @current_user.id} variant={:sun}>You</.pill>
            </div>
            <div class="meta">{user.email} · Joined {format_date(user.inserted_at)}</div>
          </div>
          <.account_menu user={user} current_user={@current_user} scope={:accounts} />
        </div>
      </div>
    </section>
    """
  end

  # The actions each view's menu can offer, in order, with their icons.
  @menu_actions %{
    accounts: [
      make_admin: "hero-shield-check",
      remove_admin: "hero-shield-exclamation",
      suspend: "hero-no-symbol"
    ],
    suspended: [restore: "hero-arrow-uturn-left"]
  }

  attr :user, :map, required: true
  attr :current_user, :map, required: true
  attr :scope, :atom, required: true

  defp account_menu(assigns) do
    %{user: user, current_user: admin, scope: scope} = assigns

    assigns =
      assign(assigns,
        can_view_as: scope == :accounts and viewable_as?(user, admin),
        actions:
          Enum.filter(@menu_actions[scope], fn {action, _} -> offer?(action, user, admin) end),
        menu_id: "account-menu-#{user.id}"
      )

    ~H"""
    <.row_menu :if={@can_view_as or @actions != []} id={@menu_id} name={@user.display_name}>
      <.link
        :if={@can_view_as}
        href={~p"/admin/impersonations/#{@user.id}"}
        method="post"
        class="row-menu-item"
        role="menuitem"
        aria-label={"View as #{@user.email}"}
      >
        <.icon name="hero-eye" class="size-4 row-menu-icon" /> View as
      </.link>
      <.row_menu_item
        :for={{action, icon} <- @actions}
        menu={@menu_id}
        icon={icon}
        danger={action == :suspend}
        id={"#{String.replace(to_string(action), "_", "-")}-#{@user.id}"}
        phx-click={JS.push_focus(to: "##{@menu_id}-trigger") |> JS.push("open_action")}
        phx-value-id={@user.id}
        phx-value-action={action}
      >
        {action_label(action)}
      </.row_menu_item>
    </.row_menu>
    """
  end

  defp offer?(:make_admin, user, admin),
    do: not User.admin?(user) and Ash.can?({user, :update_role}, admin)

  defp offer?(:remove_admin, user, admin),
    do: User.admin?(user) and Ash.can?({user, :update_role}, admin)

  defp offer?(action, user, admin), do: Ash.can?({user, action}, admin)

  attr :review, :map, required: true

  defp review_card(assigns) do
    ~H"""
    <div class="review-card" id={"review-card-#{@review.user.id}"}>
      <p class="review-lead">
        <strong>Shown to everyone else as “Suspended account”.</strong>
        The original name and email are kept here and in participation history only.
      </p>
      <p>
        <.link navigate={~p"/admin/reports?scope=handled&account_id=#{@review.user.id}"}>
          Reports about them
        </.link>
      </p>
      <div class="review-facts">
        <div>
          <p class="review-key">Suspended</p>
          <p class="review-value">
            {format_datetime(@review.user.suspended_at)}
            <small>by {suspended_by_name(@review.user)}</small>
          </p>
        </div>
        <div>
          <p class="review-key">Reason</p>
          <p class="review-value">{@review.user.suspension_reason}</p>
        </div>
      </div>
      <div>
        <p class="review-key">Flagged for review · groups they own</p>
        <div class="review-flagged">
          <p :if={@review.groups == []} class="muted review-flagged-empty">No groups to show.</p>
          <div :for={group <- @review.groups} class="review-flagged-row">
            <div>
              <div class="row-title">
                {group.name}
                <.pill variant={:warn}>Needs a look</.pill>
              </div>
              <div class="meta">
                {if group.is_public, do: "Public", else: "Private"}
              </div>
            </div>
            <.link navigate={~p"/groups/#{group.slug}"}>Open group</.link>
          </div>
        </div>
        <p class="muted review-note">
          Only groups you can normally access are shown.
        </p>
      </div>
      <div>
        <p class="review-key">Flagged for review · upcoming huddlz</p>
        <div class="review-flagged">
          <p :if={@review.huddlz == []} class="muted review-flagged-empty">
            No upcoming huddlz to show.
          </p>
          <div :for={huddl <- @review.huddlz} class="review-flagged-row">
            <div>
              <div class="row-title">
                {huddl.title}
                <.pill variant={:warn}>Needs a look</.pill>
              </div>
              <div class="meta">
                {huddl.group.name} · {format_date(huddl.starts_at)}
              </div>
            </div>
            <.link navigate={~p"/groups/#{huddl.group.slug}/huddlz/#{huddl.id}"}>Open huddl</.link>
          </div>
        </div>
        <p class="muted review-note">
          Only huddlz you can normally access are shown.
          Groups and huddlz stay as they are. Nothing is hidden or removed on their behalf; an administrator decides each one.
        </p>
      </div>
      <div class="review-foot">
        <p class="muted">
          Restore only when the suspension was a mistake. They can sign in again with a fresh session; revoked sessions and API keys stay revoked, and released spots are not rebooked.
        </p>
        <div class="review-actions">
          <button type="button" class="link-btn" phx-click="collapse_review">Collapse</button>
          <.button
            id={"review-restore-#{@review.user.id}"}
            phx-click={JS.push_focus() |> JS.push("open_action")}
            phx-value-id={@review.user.id}
            phx-value-action="restore"
          >
            Restore account
          </.button>
        </div>
      </div>
    </div>
    """
  end

  # Administrators view huddlz as other people, never as each other.
  defp viewable_as?(%{role: :admin}, _admin), do: false
  defp viewable_as?(%{id: id}, %{id: id}), do: false
  defp viewable_as?(_user, _admin), do: true

  defp suspension_meta(user) do
    "#{user.email} · Suspended #{format_date(user.suspended_at)} by #{suspended_by_name(user)} · #{user.suspension_reason}"
  end
end
