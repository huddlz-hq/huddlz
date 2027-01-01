defmodule HuddlzWeb.AdminLive.Reports do
  @moduledoc """
  The administrators' report queue at `/admin/reports`: whom members reported
  and whose words the rules check held, open or handled. Each person is one row,
  with the worst that was said about them, and opens into a card with the two ways
  to answer everything at once, the account as far as the administrator can
  ordinarily see it, and the reports. The answers are to suspend the account, with
  the same dialog Users has, or to mark the reports handled. A report never
  suspends anyone on its own; reports from several people pause a chat until then.
  """
  use HuddlzWeb, :live_view

  import HuddlzWeb.AdminLive.AccountActionDialog

  alias Huddlz.Accounts
  alias Huddlz.Accounts.AccountReport.Reason
  alias Huddlz.Accounts.User
  alias Huddlz.Communities.ChatEvents
  alias HuddlzWeb.Layouts

  require Ash.Query

  # How many reports a card starts with, and how many more each time someone asks.
  @shown 5
  @more 50

  # `:app` first: it reads the role as it stands once the page is listening,
  # so the admin gate decides on the current role, not the one just loaded.
  on_mount {HuddlzWeb.LiveUserAuth, :app}
  on_mount {HuddlzWeb.LiveUserAuth, :admin_required}

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "Reports", action: nil)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    scope = if params["scope"] == "handled", do: :handled, else: :open

    # The news of a report leads to whoever it's about, also once it's handled.
    {scope, reviewing, report_id} =
      case Accounts.get_account_report(valid_id(params["review"]),
             actor: socket.assigns.current_user,
             load: [:handled]
           ) do
        {:ok, %{handled: true} = report} -> {:handled, report.reported_user_id, report.id}
        {:ok, report} -> {:open, report.reported_user_id, report.id}
        _none -> {scope, nil, nil}
      end

    {:noreply,
     socket
     |> assign(scope: scope, account_id: valid_id(params["account_id"]))
     |> assign(reviewing: reviewing, report_id: report_id, shown: @shown)
     |> load()}
  end

  @impl true
  def handle_event("review", %{"id" => id}, socket) do
    reviewing = if socket.assigns.reviewing != id, do: valid_id(id)
    {:noreply, socket |> assign(reviewing: reviewing, report_id: nil, shown: @shown) |> load()}
  end

  def handle_event("show_more", _params, socket) do
    {:noreply, socket |> update(:shown, &(&1 + @more)) |> load()}
  end

  # What came in after the page was loaded stays open, because nobody has seen it.
  def handle_event("mark_handled", %{"id" => id}, socket) do
    %{current_user: actor, loaded_at: loaded_at, people: people} = socket.assigns
    %{reported_user: person} = Enum.find(people, &(&1.reported_user_id == id))

    false
    |> Accounts.query_to_list_account_reports(%{reported_user_id: id}, actor: actor)
    |> Ash.Query.filter(inserted_at <= ^loaded_at)
    |> Accounts.mark_report_handled!(actor: actor, bulk_options: [notify?: true])

    ChatEvents.reload_chats(id)

    {:noreply,
     socket
     |> assign(:reviewing, nil)
     |> put_flash(:info, "The reports about #{person.display_name} are handled.")
     |> load()}
  end

  def handle_event("reopen", %{"id" => id}, socket) do
    actor = socket.assigns.current_user

    with {:ok, report} <- Accounts.get_account_report(id, actor: actor),
         {:ok, _reopened} <- Accounts.reopen_report(report, actor: actor) do
      {:noreply,
       socket
       |> put_flash(:info, "Report reopened")
       |> push_patch(to: reopened_report_path(id, socket.assigns.account_id))}
    else
      _ ->
        {:noreply,
         socket
         |> put_flash(
           :error,
           "Could not reopen this report. It may already be open, expired, or have a newer open report from the same member."
         )
         |> load()}
    end
  end

  # A report only ever leads to a suspension, whatever the event asks for.
  # The reason starts as what was reported.
  def handle_event("open_action", %{"id" => id}, socket) do
    %{current_user: actor, people: people} = socket.assigns
    report = Enum.find(people, &(&1.reported_user_id == id))
    params = if report, do: %{"reason" => reason_label(report)}, else: %{}

    case Accounts.get_user(id, actor: actor) do
      {:ok, user} ->
        {:noreply, assign(socket, :action, account_action(:suspend, user, actor, params))}

      _ ->
        {:noreply, put_flash(socket, :error, "User not found")}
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

  def handle_event("confirm_action", params, %{assigns: %{action: action}} = socket) do
    case AshPhoenix.Form.submit(action.form, params: params["form"] || %{}) do
      {:ok, suspended} ->
        {:noreply,
         socket
         |> assign(action: nil, reviewing: nil)
         |> put_flash(
           :info,
           "#{suspended.display_name} is suspended, and the reports about them are handled."
         )
         |> load()}

      {:error, form} ->
        {:noreply, assign(socket, :action, %{action | form: form})}
    end
  end

  @impl true
  def handle_info({news, _id}, socket) when news in [:account_changed, :report_changed],
    do: {:noreply, load(socket)}

  # ── data ────────────────────────────────────────────────────────────

  @loads [
    :source,
    :handled,
    reporter: [],
    handled_by: [],
    reported_user: [
      :current_profile_picture_url,
      :chat_paused,
      :open_report_count,
      :suspended_by
    ]
  ]

  defp load(socket) do
    %{scope: scope, account_id: account_id, current_user: actor} = socket.assigns
    only = %{reported_user_id: account_id}

    socket
    |> assign(:loaded_at, DateTime.utc_now())
    |> assign(:people, reports(socket, only, one_each(order(scope))))
    |> load_reviewed()
    |> assign(:open_count, Accounts.count_account_reports!(false, only, actor: actor))
    |> assign(:handled_count, Accounts.count_account_reports!(true, only, actor: actor))
    |> assign(:open_report_count, Accounts.count_account_reports!(false, actor: actor))
  end

  defp load_reviewed(%{assigns: %{reviewing: nil}} = socket),
    do: assign(socket, reports: [], more?: false)

  # The report someone followed the news of comes first, wherever it stands.
  defp load_reviewed(%{assigns: %{scope: scope, reviewing: id, shown: shown}} = socket) do
    about = %{reported_user_id: id}
    followed = reports(socket, about, filter: [id: [in: List.wrap(socket.assigns.report_id)]])
    others = reports(socket, about, sort: order(scope), limit: shown + 1)
    reports = Enum.uniq_by(followed ++ others, & &1.id)

    assign(socket, reports: Enum.take(reports, shown), more?: length(reports) > shown)
  end

  defp reports(%{assigns: %{scope: scope, current_user: actor}}, about, query),
    do:
      Accounts.list_account_reports!(scope == :handled, about,
        actor: actor,
        load: @loads,
        query: query
      )

  defp one_each(order), do: [distinct: :reported_user_id, distinct_sort: order, sort: order]

  defp order(:open), do: [urgent: :desc, inserted_at: :desc]
  # Reports handled together keep the order they had, down to the last.
  defp order(:handled), do: [handled_at: :desc, inserted_at: :desc]

  defp reports_path(scope, nil), do: ~p"/admin/reports?scope=#{scope}"
  defp reports_path(scope, id), do: ~p"/admin/reports?scope=#{scope}&account_id=#{id}"

  defp reopened_report_path(id, nil), do: ~p"/admin/reports?review=#{id}"

  defp reopened_report_path(id, account_id),
    do: ~p"/admin/reports?review=#{id}&account_id=#{account_id}"

  defp can_suspend?(user, actor),
    do: not User.suspended?(user) and Ash.can?({user, :suspend}, actor)

  defp valid_id(value) do
    case Ecto.UUID.cast(value) do
      {:ok, id} -> id
      :error -> nil
    end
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
      active_admin_section={:reports}
      open_report_count={@open_report_count}
    >
      <.page_head title="Reports">
        Whom members reported, and whose words the rules check held. A report never suspends anyone on its own; you decide once for each person.
      </.page_head>

      <div class="admin-users-bar">
        <div class="chip-group">
          <.chip patch={reports_path(:open, @account_id)} active={@scope == :open} count={@open_count}>
            Open
          </.chip>
          <.chip
            patch={reports_path(:handled, @account_id)}
            active={@scope == :handled}
            count={@handled_count}
          >
            Handled
          </.chip>
        </div>
      </div>

      <p :if={@account_id} class="mb-4 text-sm">
        Showing reports for one account. <.link patch={~p"/admin/reports"}>All reports</.link>
      </p>

      <div id="reports-queue" class="panel roster">
        <section class="role-section" aria-labelledby="reports-heading">
          <div class="role-section-head">
            <h3 id="reports-heading">{scope_heading(@scope)}</h3>
            <span class="muted role-section-hint">{scope_order(@scope)}</span>
          </div>
          <p :if={@people == []} class="muted role-section-empty">{empty_copy(@scope)}</p>
          <div class="row-list">
            <div
              :for={report <- @people}
              id={"person-#{report.reported_user_id}"}
              class="row member-row report-row"
            >
              <.person_mark user={report.reported_user} />
              <div class="member-copy">
                <div class="row-title">
                  {report.reported_user.display_name}
                  <.pill
                    :if={not report.handled and report.reported_user.open_report_count > 1}
                    variant={:sun}
                  >
                    {report.reported_user.open_report_count} reports
                  </.pill>
                  <.pill
                    :if={report.handled and report.reported_user.open_report_count > 0}
                    variant={:warn}
                  >
                    {report.reported_user.open_report_count} still open
                  </.pill>
                  <.pill :if={report.reported_user.chat_paused} variant={:warn}>Chat paused</.pill>
                  <.pill :if={User.suspended?(report.reported_user)} variant={:violet}>
                    Suspended {format_date(report.reported_user.suspended_at)}
                  </.pill>
                </div>
                <.what_was_said :if={@reviewing != report.reported_user_id} report={report} />
              </div>
              <div class="account-row-actions">
                <.button
                  id={"review-#{report.reported_user_id}"}
                  phx-click="review"
                  phx-value-id={report.reported_user_id}
                  aria-expanded={@reviewing == report.reported_user_id}
                >
                  {if @reviewing == report.reported_user_id, do: "Close", else: "Review"}
                </.button>
                <.report_row_menu report={report} current_user={@current_user} />
              </div>
              <.review_card
                :if={@reviewing == report.reported_user_id}
                id={"report-#{@report_id || report.id}"}
                report={report}
                reports={@reports}
                more?={@more?}
                current_user={@current_user}
              />
            </div>
          </div>
        </section>
      </div>

      <.account_action_dialog :if={@action} action={@action} />
    </Layouts.app>
    """
  end

  attr :report, :map, required: true
  attr :current_user, :map, required: true

  defp report_row_menu(assigns) do
    assigns =
      assign(assigns,
        can_suspend: can_suspend?(assigns.report.reported_user, assigns.current_user),
        menu_id: "report-menu-#{assigns.report.reported_user_id}"
      )

    ~H"""
    <.row_menu id={@menu_id} name={@report.reported_user.display_name}>
      <.link navigate={users_link(@report.reported_user)} class="row-menu-item" role="menuitem">
        <.icon name="hero-user" class="size-4 row-menu-icon" /> Open in Users
      </.link>
      <.row_menu_item
        :if={@can_suspend}
        menu={@menu_id}
        icon="hero-no-symbol"
        danger
        id={"suspend-#{@report.reported_user_id}"}
        phx-click={JS.push_focus(to: "##{@menu_id}-trigger") |> JS.push("open_action")}
        phx-value-id={@report.reported_user_id}
      >
        Suspend account
      </.row_menu_item>
      <hr :if={not @report.handled} class="row-menu-divider" role="separator" />
      <.row_menu_item
        :if={not @report.handled}
        menu={@menu_id}
        icon="hero-check-circle"
        id={"handle-#{@report.reported_user_id}"}
        phx-click="mark_handled"
        phx-value-id={@report.reported_user_id}
      >
        Mark handled
      </.row_menu_item>
    </.row_menu>
    """
  end

  # One report: what's wrong, who says so, from where, and the words.
  attr :report, :map, required: true

  defp what_was_said(assigns) do
    ~H"""
    <div class="meta report-meta">
      <.reason_pill report={@report} />
      <span :if={@report.reporter}>by <strong>{@report.reporter.display_name}</strong></span>
      <span>
        <.source_label source={@report.source} type={@report.source_type} />
        · {format_datetime(@report.inserted_at)}
      </span>
      <span :if={@report.handled}>
        Handled by {handled_by_name(@report)} {format_date(@report.handled_at)}
      </span>
    </div>
    <p :if={said(@report)} class="report-quote review-words">“{said(@report)}”</p>
    <p :if={is_nil(said(@report))} class="report-quote muted">No details</p>
    <p :if={held?(@report)} class="meta">
      Reads as {@report.held_as || "a threat or a risk to a child"}. It wasn't sent.
    </p>
    """
  end

  attr :id, :string, required: true, doc: "where the news of a report leads"
  attr :report, :map, required: true, doc: "the one that stands for the person"
  attr :reports, :list, required: true
  attr :more?, :boolean, required: true
  attr :current_user, :map, required: true

  defp review_card(assigns) do
    user = assigns.report.reported_user
    can_suspend = can_suspend?(user, assigns.current_user)
    assigns = assign(assigns, user: user, can_suspend: can_suspend)

    ~H"""
    <div class="review-card" id={@id} phx-hook="KeepInView">
      <div :if={@can_suspend or not @report.handled} class="review-foot">
        <p :if={not @report.handled} class="muted">
          {if @can_suspend, do: "Suspending closes every report about them. "}Mark handled closes them and {if @user.chat_paused,
            do: "brings their chat messages back.",
            else: "leaves the account as it is."}
        </p>
        <div class="review-actions">
          <.button
            :if={not @report.handled}
            id={"review-handle-#{@user.id}"}
            phx-click="mark_handled"
            phx-value-id={@user.id}
          >
            <.icon name="hero-check-circle" class="size-4" /> Mark handled
          </.button>
          <.button
            :if={@can_suspend}
            id={"review-suspend-#{@user.id}"}
            variant={:destructive}
            phx-click={JS.push_focus() |> JS.push("open_action")}
            phx-value-id={@user.id}
          >
            <.icon name="hero-no-symbol" class="size-4" /> Suspend account
          </.button>
        </div>
      </div>
      <div>
        <p class="review-key">Account</p>
        <p class="review-value">
          {account_status(@user)}
          <small>{@user.email} · <.link navigate={users_link(@user)}>Open in Users</.link></small>
        </p>
      </div>
      <div class="review-flagged">
        <div :for={report <- @reports} class="review-report">
          <.what_was_said report={report} />
          <button
            :if={report.handled}
            type="button"
            class="link-btn"
            phx-click="reopen"
            phx-value-id={report.id}
          >
            Reopen
          </button>
        </div>
      </div>
      <.button :if={@more?} phx-click="show_more" class="self-start">Show more</.button>
    </div>
    """
  end

  attr :report, :map, required: true

  defp reason_pill(assigns) do
    ~H"""
    <.pill variant={reason_variant(@report)}>{reason_label(@report)}</.pill>
    """
  end

  defp reason_variant(%{held_words: words}) when is_binary(words), do: :violet
  defp reason_variant(%{reason: :threat}), do: :violet
  defp reason_variant(%{reason: :spam}), do: :warn
  defp reason_variant(_report), do: :muted

  attr :source, :any, required: true
  attr :type, :atom, required: true

  defp source_label(%{source: nil} = assigns),
    do: ~H"<span>from {closed_door(@type)}</span>"

  defp source_label(assigns) do
    ~H"""
    <span>from <.link navigate={source_path(@source)}>{@source.name}</.link></span>
    """
  end

  defp source_path(%{kind: :group, group_slug: slug}), do: ~p"/groups/#{slug}"

  defp source_path(%{kind: :huddl, id: id, group_slug: slug}),
    do: ~p"/groups/#{slug}/huddlz/#{id}"

  # ── copy ────────────────────────────────────────────────────────────

  defp scope_heading(:open), do: "Open"
  defp scope_heading(:handled), do: "Handled"

  defp scope_order(:open), do: "Threats first, then newest"
  defp scope_order(:handled), do: "Latest first"

  defp empty_copy(:open), do: "Nothing to review."
  defp empty_copy(:handled), do: "Nothing has been handled yet."

  defp reason_label(%{held_words: words}) when is_binary(words), do: "Held by the rules check"
  defp reason_label(%{reason: reason}), do: Reason.label(reason)

  defp held?(report), do: is_binary(report.held_words)

  # The words staff read: the person's own when they were held, otherwise the reporter's.
  defp said(report), do: report.held_words || report.details

  defp closed_door(:huddl), do: "a huddl you cannot open"
  defp closed_door(:group), do: "a group you cannot open"
  defp closed_door(_type), do: "somewhere no longer available"

  defp account_status(%User{suspended_at: %DateTime{} = at} = user),
    do: "Suspended #{format_date(at)} by #{suspended_by_name(user)}"

  defp account_status(%User{deleted_at: %DateTime{} = at, held_inbox: nil}),
    do: "Deleted #{format_date(at)}"

  defp account_status(%User{deleted_at: %DateTime{} = at}),
    do:
      "Deleted #{format_date(at)}. Their inbox cannot join again while a report is open. Suspend to keep it out."

  defp account_status(user), do: "Active · joined #{format_date(user.inserted_at)}"

  defp handled_by_name(%{handled_by: %User{display_name: name}}), do: name
  defp handled_by_name(_report), do: "an administrator"

  defp users_link(%User{suspended_at: %DateTime{}} = user),
    do: ~p"/admin/users?scope=suspended&q=#{user.email}"

  defp users_link(user), do: ~p"/admin/users?q=#{user.email}"
end
