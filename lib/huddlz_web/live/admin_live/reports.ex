defmodule HuddlzWeb.AdminLive.Reports do
  @moduledoc """
  The administrators' report queue at `/admin/reports`: what members asked
  an administrator to look at, open or handled, newest first. A row opens
  into a review card with the reporter's words, the account as far as the
  administrator can ordinarily see it, the other open reports on it, the
  same suspend dialog Users has, and Mark handled. A report never
  suspends anyone on its own. Words the rules check held are here too, with
  the words in place of a reporter's.
  """
  use HuddlzWeb, :live_view

  import HuddlzWeb.AdminLive.AccountActionDialog

  alias Huddlz.Accounts
  alias Huddlz.Accounts.User
  alias HuddlzWeb.Layouts

  # `:app` first: it reads the role as it stands once the page is listening,
  # so the admin gate decides on the current role, not the one just loaded.
  on_mount {HuddlzWeb.LiveUserAuth, :app}
  on_mount {HuddlzWeb.LiveUserAuth, :admin_required}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Reports")
     |> assign(:action, nil)
     |> assign(:review, nil)
     |> stream_configure(:reports, dom_id: &"report-#{&1.id}")
     |> stream(:reports, [])}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    review_id = valid_id(params["review"])

    socket =
      socket
      |> assign(:scope, scope(params["scope"], review_id, socket.assigns.current_user))
      |> assign(:account_id, valid_id(params["account_id"]))
      |> assign(:review, nil)
      |> load_reports()

    {:noreply, set_review(socket, review_id && build_review(review_id, socket))}
  end

  # A link to one report opens the list it's in now.
  defp scope(nil, review_id, actor) when is_binary(review_id) do
    case Accounts.get_account_report(review_id, actor: actor, load: [:handled]) do
      {:ok, %{handled: true}} -> :handled
      _ -> :open
    end
  end

  defp scope("handled", _review_id, _actor), do: :handled
  defp scope(_scope, _review_id, _actor), do: :open

  @impl true
  def handle_event("review", %{"id" => id}, socket) do
    review =
      if socket.assigns.review && socket.assigns.review.report.id == id,
        do: nil,
        else: build_review(id, socket)

    {:noreply, set_review(socket, review)}
  end

  def handle_event("collapse_review", _params, socket) do
    {:noreply, set_review(socket, nil)}
  end

  def handle_event("mark_handled", %{"id" => id}, socket) do
    actor = socket.assigns.current_user

    with {:ok, report} <- Accounts.get_account_report(id, actor: actor),
         {:ok, _handled} <- Accounts.mark_report_handled(report, actor: actor) do
      {:noreply,
       socket
       |> assign(:review, nil)
       |> put_flash(:info, "Report handled")
       |> load_reports()}
    else
      _ ->
        {:noreply,
         socket |> put_flash(:error, "That report is already handled.") |> load_reports()}
    end
  end

  def handle_event("reopen", %{"id" => id}, socket) do
    actor = socket.assigns.current_user

    with {:ok, report} <- Accounts.get_account_report(id, actor: actor),
         {:ok, _reopened} <- Accounts.reopen_report(report, actor: actor) do
      {:noreply,
       socket
       |> assign(:review, nil)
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
         |> load_reports()}
    end
  end

  # A report only ever leads to a suspension, whatever the event asks for.
  def handle_event("open_action", %{"id" => id}, socket) do
    actor = socket.assigns.current_user

    case Accounts.get_user(id, actor: actor) do
      {:ok, user} -> {:noreply, assign(socket, :action, account_action(:suspend, user, actor))}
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

  def handle_event("confirm_action", params, %{assigns: %{action: action}} = socket) do
    case AshPhoenix.Form.submit(action.form, params: params["form"] || %{}) do
      {:ok, suspended} ->
        {:noreply,
         socket
         |> assign(:action, nil)
         |> put_flash(:info, "#{suspended.display_name} is suspended")
         |> load_reports()
         |> refresh_review()}

      {:error, form} ->
        {:noreply, assign(socket, :action, %{action | form: form})}
    end
  end

  # ── data ────────────────────────────────────────────────────────────

  @loads [
    :source,
    :handled,
    reporter: [:current_profile_picture_url],
    handled_by: [],
    reported_user: [:current_profile_picture_url, :open_report_count, :suspended_by]
  ]

  defp load_reports(%{assigns: %{scope: scope}} = socket) do
    actor = socket.assigns.current_user
    filter = %{reported_user_id: socket.assigns.account_id}

    reports =
      Accounts.list_account_reports!(scope == :handled, filter, actor: actor, load: @loads)

    socket
    |> assign(:reports_empty, reports == [])
    |> assign(:report_summary, summary(reports))
    |> stream(:reports, reports, reset: true)
    |> assign(:open_count, Accounts.count_account_reports!(false, filter, actor: actor))
    |> assign(:handled_count, Accounts.count_account_reports!(true, filter, actor: actor))
    |> assign(:open_report_count, Accounts.count_account_reports!(false, actor: actor))
  end

  defp build_review(report_id, socket) do
    actor = socket.assigns.current_user

    case Accounts.list_account_reports!(
           socket.assigns.scope == :handled,
           %{reported_user_id: socket.assigns.account_id},
           actor: actor,
           load: @loads,
           query: [filter: [id: report_id]]
         ) do
      [] ->
        nil

      [report] ->
        others =
          Accounts.list_account_reports!(false, %{reported_user_id: report.reported_user_id},
            actor: actor,
            load: [:source, reporter: []],
            query: [filter: [id: [not_eq: report.id]]]
          )

        %{report: report, others: others}
    end
  end

  defp set_review(socket, review) do
    previous = socket.assigns.review
    socket |> assign(:review, review) |> refresh_row(previous) |> refresh_row(review)
  end

  defp refresh_row(socket, nil), do: socket
  defp refresh_row(socket, %{report: report}), do: stream_insert(socket, :reports, report)

  defp refresh_review(%{assigns: %{review: nil}} = socket), do: socket

  defp refresh_review(%{assigns: %{review: %{report: %{id: id}}}} = socket) do
    review = build_review(id, socket)
    socket |> assign(:review, review) |> refresh_row(review)
  end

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
        What members asked an administrator to look at, and what the rules check held. A report never suspends anyone on its own; you decide from the account.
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
            <span class="muted count">{@report_summary}</span>
            <span class="muted role-section-hint">
              Newest first · a report expires two years after it was sent
            </span>
          </div>
          <p :if={@reports_empty} class="muted role-section-empty">{empty_copy(@scope)}</p>
          <div class="row-list" id="report-rows" phx-update="stream">
            <div
              :for={{dom_id, report} <- @streams.reports}
              id={dom_id}
              class="row member-row report-row"
            >
              <.person_mark user={report.reported_user} />
              <div class="member-copy">
                <div class="row-title">
                  {report.reported_user.display_name}
                  <.pill
                    :if={not report.handled and report.reported_user.open_report_count > 1}
                    variant={:cyan}
                  >
                    {report.reported_user.open_report_count} open
                  </.pill>
                  <.pill :if={User.suspended?(report.reported_user)} variant={:magenta}>
                    Suspended {format_date(report.reported_user.suspended_at)}
                  </.pill>
                </div>
                <div class="meta report-meta">
                  <.reason_pill report={report} />
                  <span :if={report.reporter}>
                    by <strong>{report.reporter.display_name}</strong>
                  </span>
                  <span>
                    {report.reporter && "· "}<.source_label
                      source={report.source}
                      type={report.source_type}
                    />
                  </span>
                  <span>· {format_datetime(report.inserted_at)}</span>
                  <span :if={report.handled}>
                    · Handled by {handled_by_name(report)} {format_date(report.handled_at)}
                  </span>
                </div>
                <p :if={said(report)} class="report-quote">“{said(report)}”</p>
                <p :if={is_nil(said(report))} class="report-quote muted">No details</p>
              </div>
              <div class="account-row-actions">
                <.button
                  id={"review-#{report.id}"}
                  phx-click="review"
                  phx-value-id={report.id}
                  aria-expanded={@review != nil && @review.report.id == report.id}
                >
                  Review
                </.button>
                <.report_row_menu report={report} current_user={@current_user} />
              </div>
              <.review_card
                :if={@review && @review.report.id == report.id}
                review={@review}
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
        menu_id: "report-menu-#{assigns.report.id}"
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
        id={"suspend-#{@report.id}"}
        phx-click="open_action"
        phx-value-id={@report.reported_user.id}
      >
        Suspend account
      </.row_menu_item>
      <hr :if={not @report.handled} class="row-menu-divider" role="separator" />
      <.row_menu_item
        :if={not @report.handled}
        menu={@menu_id}
        icon="hero-check-circle"
        id={"handle-#{@report.id}"}
        phx-click="mark_handled"
        phx-value-id={@report.id}
      >
        Mark handled
      </.row_menu_item>
    </.row_menu>
    """
  end

  attr :review, :map, required: true
  attr :current_user, :map, required: true

  defp review_card(assigns) do
    report = assigns.review.report

    assigns =
      assign(assigns,
        report: report,
        user: report.reported_user,
        can_suspend: can_suspend?(report.reported_user, assigns.current_user)
      )

    ~H"""
    <div class="review-card" id={"review-card-#{@report.id}"}>
      <p class="review-lead">
        <strong>{reported_by(@report)}</strong>
        on {format_datetime(@report.inserted_at)},
        <.source_label
          source={@report.source}
          type={@report.source_type}
          through={
            if @report.source_type == :huddl, do: "the huddl page for ", else: "the members of "
          }
        />.
      </p>
      <div class="review-facts review-facts-3">
        <div>
          <p class="review-key">What's wrong</p>
          <p class="review-value">
            {reason_label(@report)}
            <small :if={held?(@report)}>Reads as {@report.held_as || "a threat or a risk to a child"}</small>
          </p>
        </div>
        <div>
          <p class="review-key">{if held?(@report), do: "What they wrote", else: "Details"}</p>
          <p class="review-value">
            <span class="review-words">{said(@report) || "No details"}</span>
            <small :if={held?(@report)}>It wasn't sent.</small>
          </p>
        </div>
        <div>
          <p class="review-key">Account</p>
          <p class="review-value">
            {account_status(@user)}
            <small>
              {@user.email} · <.link navigate={users_link(@user)}>Open in Users</.link>
            </small>
          </p>
        </div>
      </div>
      <div>
        <p class="review-key">Also open on this account</p>
        <div class="review-flagged">
          <p :if={@review.others == []} class="muted review-flagged-empty">
            No other open reports.
          </p>
          <div :for={other <- @review.others} class="review-flagged-row">
            <div>
              <div class="row-title">
                <.reason_pill report={other} />
                {other.reporter && other.reporter.display_name}
              </div>
              <div class="meta">
                <.source_label source={other.source} type={other.source_type} />
                · {said(other) || "no details"}
              </div>
            </div>
            <span class="muted">{format_date(other.inserted_at)}</span>
          </div>
        </div>
      </div>
      <div class="review-foot">
        <p class="muted">
          Mark handled closes this report only. Suspending is your call, never automatic. Report details and reporter identities are visible only to huddlz staff; no report notification is sent to the reported person.
        </p>
        <div class="review-actions">
          <button type="button" class="link-btn" phx-click="collapse_review">Collapse</button>
          <.button
            :if={@can_suspend}
            id={"review-suspend-#{@report.id}"}
            phx-click="open_action"
            phx-value-id={@user.id}
          >
            <.icon name="hero-no-symbol" class="size-4" /> Suspend account
          </.button>
          <.button
            :if={@report.handled}
            id={"review-reopen-#{@report.id}"}
            phx-click="reopen"
            phx-value-id={@report.id}
            phx-disable-with="Reopening..."
          >
            Reopen
          </.button>
          <.button
            :if={not @report.handled}
            id={"review-handle-#{@report.id}"}
            variant={:primary}
            phx-click="mark_handled"
            phx-value-id={@report.id}
          >
            <.icon name="hero-check-circle" class="size-4" /> Mark handled
          </.button>
        </div>
      </div>
    </div>
    """
  end

  attr :report, :map, required: true

  defp reason_pill(assigns) do
    ~H"""
    <.pill variant={reason_variant(@report)}>{reason_label(@report)}</.pill>
    """
  end

  defp reason_variant(%{held_words: words}) when is_binary(words), do: :magenta
  defp reason_variant(%{reason: :spam}), do: :warn
  defp reason_variant(_report), do: :muted

  attr :source, :any, required: true
  attr :type, :atom, required: true

  attr :through, :string, default: nil, doc: "words before the source, ending in a space"

  defp source_label(%{source: nil} = assigns),
    do: ~H"<span>from {closed_door(@type)}</span>"

  defp source_label(assigns) do
    ~H"""
    <span>from {@through}<.link navigate={source_path(@source)}>{@source.name}</.link></span>
    """
  end

  defp source_path(%{kind: :group, group_slug: slug}), do: ~p"/groups/#{slug}"

  defp source_path(%{kind: :huddl, id: id, group_slug: slug}),
    do: ~p"/groups/#{slug}/huddlz/#{id}"

  # ── copy ────────────────────────────────────────────────────────────

  defp scope_heading(:open), do: "Open"
  defp scope_heading(:handled), do: "Handled"

  defp empty_copy(:open), do: "Nothing to review."
  defp empty_copy(:handled), do: "Nothing has been handled yet."

  defp summary(reports) do
    accounts = reports |> Enum.map(& &1.reported_user_id) |> Enum.uniq() |> length()

    ngettext("1 report", "%{count} reports", length(reports)) <>
      " · " <> ngettext("1 account", "%{count} accounts", accounts)
  end

  defp reason_label(%{held_words: words}) when is_binary(words), do: "Held by the rules check"
  defp reason_label(%{reason: :spam}), do: "Spam or advertising"
  defp reason_label(%{reason: :other}), do: "Other"

  defp held?(report), do: is_binary(report.held_words)

  # The words staff read: the person's own when they were held, otherwise the reporter's.
  defp said(report), do: report.held_words || report.details

  defp reported_by(%{reporter: nil}), do: "Held by the rules check"
  defp reported_by(%{reporter: reporter}), do: "Reported by #{reporter.display_name}"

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
