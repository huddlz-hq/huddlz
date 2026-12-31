defmodule HuddlzWeb.ReportAccount do
  @moduledoc """
  Reporting an account from wherever a member can already see a person:
  the who's going list, a group's member grid, a huddl's organized-by
  line and the organizer roster. One menu item, one dialog, one thanks.

  A LiveView mounts `on_mount HuddlzWeb.ReportAccount` to answer the
  dialog's events, renders `<.person_menu>` (or `<.report_menu>` behind
  its own trigger) next to each person it may offer the item for, and
  `<.report_account_dialog>` once. Who may report whom is decided by
  `Huddlz.Accounts.AccountReport`; `offer?/3` only keeps the item off
  people it could never apply to.
  """
  use Phoenix.Component

  import HuddlzWeb.Components.Button
  import HuddlzWeb.Components.Icon
  import HuddlzWeb.Components.Input, only: [textarea: 1, visible_errors: 1]
  import HuddlzWeb.Components.Modal
  import HuddlzWeb.Components.RowMenu
  import Phoenix.LiveView

  alias Huddlz.Accounts
  alias Huddlz.Accounts.{AccountReport, User}
  alias Huddlz.Accounts.AccountReport.Reason
  alias Phoenix.LiveView.JS

  @thanks "Thanks—we've received your report."

  @doc "The one reporter-facing message."
  def thanks, do: @thanks

  @doc """
  Whether to show "Report account" for this person at all: the viewer is
  a confirmed member, not an administrator (they suspend from Users), and
  the person is someone else whose account is not already suspended.
  """
  def offer?(%User{} = viewer, person_id, suspended?) when is_binary(person_id) do
    is_nil(Ash.Resource.get_metadata(viewer, :impersonation)) and
      not is_nil(viewer.confirmed_at) and not User.admin?(viewer) and
      viewer.id != person_id and not suspended?
  end

  def offer?(_viewer, _person_id, _suspended?), do: false

  def on_mount(:default, _params, _session, socket) do
    {:cont,
     socket
     |> assign(:report, nil)
     |> attach_hook(:report_account, :handle_event, &handle_report_event/3)}
  end

  defp handle_report_event("open_report", params, socket) do
    {:halt, open(socket, params)}
  end

  defp handle_report_event("validate_report", %{"report" => params}, socket) do
    {:halt, update_report(socket, &%{&1 | form: AshPhoenix.Form.validate(&1.form, params)})}
  end

  defp handle_report_event("submit_report", params, socket) do
    {:halt, submit(socket, params["report"] || %{})}
  end

  defp handle_report_event("cancel_report", _params, socket) do
    {:halt, assign(socket, :report, nil)}
  end

  defp handle_report_event(_event, _params, socket), do: {:cont, socket}

  defp open(socket, %{"user-id" => user_id} = params) do
    viewer = socket.assigns[:current_user]

    with true <- offer?(viewer, user_id, false),
         {:ok, %User{} = user} <- Accounts.get_user_for_others(user_id, actor: viewer),
         false <- User.suspended?(user) do
      source = %{
        "reported_user_id" => user.id,
        "source_type" => params["source-type"],
        "source_id" => params["source-id"]
      }

      form =
        AccountReport
        |> AshPhoenix.Form.for_create(:report,
          actor: viewer,
          as: "report",
          transform_params: fn _form, params, _phase -> Map.merge(params, source) end
        )
        |> AshPhoenix.Form.validate(Map.take(params, ["details"]), errors: false)

      assign(socket, :report, %{user: user, form: to_form(form)})
    else
      _ -> put_flash(socket, :error, "That account cannot be reported.")
    end
  end

  defp open(socket, _params), do: socket

  defp submit(%{assigns: %{report: nil}} = socket, _params), do: socket

  # A submit with no choice carries no "reason" param at all; naming it
  # marks the field as used so its error shows.
  defp submit(%{assigns: %{report: report}} = socket, params) do
    case AshPhoenix.Form.submit(report.form, params: Map.put_new(params, "reason", "")) do
      {:ok, _report} ->
        socket |> assign(:report, nil) |> put_flash(:info, @thanks)

      {:error, form} ->
        if field_errors?(form) do
          assign(socket, :report, %{report | form: form})
        else
          socket |> assign(:report, nil) |> put_flash(:error, "That account cannot be reported.")
        end
    end
  end

  defp field_errors?(form) do
    form
    |> AshPhoenix.Form.errors()
    |> Enum.any?(fn {field, _message} -> field in [:reason, :details] end)
  end

  defp update_report(%{assigns: %{report: nil}} = socket, _fun), do: socket
  defp update_report(socket, fun), do: assign(socket, :report, fun.(socket.assigns.report))

  # ── components ──────────────────────────────────────────────────────

  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :user_id, :string, required: true
  attr :source, :any, required: true, doc: "`{:huddl, id}` or `{:group, id}`"
  attr :class, :any, default: nil

  @doc "A ⋯ trigger and the one-item menu behind it."
  def person_menu(assigns) do
    ~H"""
    <.row_menu id={@id} name={@name} class={["person-menu", @class]}>
      <.report_menu_item menu={@id} user_id={@user_id} source={@source} />
    </.row_menu>
    """
  end

  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :user_id, :string, required: true
  attr :source, :any, required: true

  @doc "The popover menu alone, for a caller that supplies its own trigger."
  def report_menu(assigns) do
    ~H"""
    <.row_menu_popover id={@id} name={@name}>
      <.report_menu_item menu={@id} user_id={@user_id} source={@source} />
    </.row_menu_popover>
    """
  end

  attr :menu, :string, required: true
  attr :user_id, :string, required: true
  attr :source, :any, required: true
  attr :divider, :boolean, default: false
  attr :label, :string, default: "Report account"
  attr :details, :string, default: nil, doc: "what to start the details with"

  @doc "The \"Report account\" item, for a menu that already has others."
  def report_menu_item(assigns) do
    {source_type, source_id} = assigns.source
    assigns = assign(assigns, source_type: source_type, source_id: source_id)

    ~H"""
    <hr :if={@divider} class="row-menu-divider" role="separator" />
    <.row_menu_item
      menu={@menu}
      icon="hero-flag"
      id={"#{@menu}-report"}
      phx-click={JS.push_focus(to: "##{@menu}-trigger") |> JS.push("open_report")}
      phx-value-user-id={@user_id}
      phx-value-source-type={@source_type}
      phx-value-source-id={@source_id}
      phx-value-details={@details}
    >
      {@label}
    </.row_menu_item>
    """
  end

  attr :report, :map, required: true

  def report_account_dialog(assigns) do
    assigns =
      assigns
      |> assign(:form, assigns.report.form)
      |> assign(:name, assigns.report.user.display_name)
      |> assign(:reason_errors, visible_errors(assigns.report.form[:reason]))

    ~H"""
    <.modal id="report-account-dialog" show on_cancel={JS.push("cancel_report")}>
      <.report_head dialog="report-account-dialog" title={"Report #{@name}?"}>
        Only huddlz staff can review your report and see who sent it. We won't notify {@name} or send you updates about the outcome.
      </.report_head>

      <.form
        for={@form}
        id="report-account-form"
        phx-submit="submit_report"
        phx-change="validate_report"
        class="mt-6"
      >
        <fieldset
          class="report-reasons"
          aria-describedby={@reason_errors != [] && "report-reason-error"}
        >
          <legend class="form-label">What's wrong</legend>
          <.reason_option
            :for={reason <- Reason.values()}
            field={@form[:reason]}
            reason={reason}
            invalid={@reason_errors != []}
          />
          <p
            :for={msg <- @reason_errors}
            id="report-reason-error"
            class="form-error report-reason-error"
            role="alert"
          >
            <.icon name="hero-exclamation-triangle" class="size-4" /> {msg}
          </p>
        </fieldset>

        <.textarea
          field={@form[:details]}
          id="report-details"
          label="Details"
          rows="3"
          placeholder="What you saw, in a sentence or two."
          help="Optional. Shared with huddlz staff along with your name."
        />

        <div class="delete-confirm-actions">
          <.button id="report-account-cancel" phx-click="cancel_report">Cancel</.button>
          <.button
            id="report-account-confirm"
            type="submit"
            variant={:primary}
            phx-disable-with="Sending..."
          >
            <.icon name="hero-flag" class="size-4" /> Report account
          </.button>
        </div>
      </.form>
    </.modal>
    """
  end

  attr :dialog, :string, required: true, doc: "the id of the dialog it names"
  attr :title, :string, required: true
  slot :inner_block, required: true

  @doc "The top of a dialog that reports something."
  def report_head(assigns) do
    ~H"""
    <div class="report-head">
      <span class="report-flag" aria-hidden="true"><.icon name="hero-flag" class="size-5" /></span>
      <div class="pr-8">
        <h2 id={"#{@dialog}-title"} class="text-xl font-bold text-base-content">{@title}</h2>
        <p class="mt-3 line-clamp-4 text-sm leading-6 text-base-content/70">
          {render_slot(@inner_block)}
        </p>
      </div>
    </div>
    """
  end

  attr :field, Phoenix.HTML.FormField, required: true
  attr :reason, :atom, required: true
  attr :invalid, :boolean, default: false

  defp reason_option(assigns) do
    assigns =
      assigns
      |> assign(:radio_id, "report-reason-#{assigns.reason}")
      |> assign(:checked, to_string(assigns.field.value) == to_string(assigns.reason))

    ~H"""
    <div class={["report-option", @checked && "is-active", @invalid && "is-invalid"]}>
      <input
        id={@radio_id}
        type="radio"
        name={@field.name}
        value={@reason}
        checked={@checked}
        class="choice-control-input"
        aria-invalid={@invalid && "true"}
      />
      <span class="report-option-radio" aria-hidden="true"></span>
      <span class="report-option-copy">
        <label for={@radio_id} class="report-option-title">{Reason.label(@reason)}</label>
        <span class="report-option-desc">{Reason.description(@reason)}</span>
      </span>
    </div>
    """
  end
end
