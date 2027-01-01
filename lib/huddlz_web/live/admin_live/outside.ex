defmodule HuddlzWeb.AdminLive.Outside do
  @moduledoc """
  What people say about Outside, at `/admin/outside`, while it is an experiment.
  """
  use HuddlzWeb, :live_view

  alias Huddlz.Accounts
  alias HuddlzWeb.Layouts

  # `:app` first, as on the other admin pages: the gate decides on the role it reads.
  on_mount {HuddlzWeb.LiveUserAuth, :app}
  on_mount {HuddlzWeb.LiveUserAuth, :admin_required}

  @impl true
  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user

    feedback =
      Accounts.list_outside_feedback!(
        actor: actor,
        query: [sort: [updated_at: :desc]],
        load: [:user]
      )

    {likes, dislikes} = Enum.split_with(feedback, & &1.likes)

    {:ok,
     assign(socket,
       page_title: "Outside",
       feedback: feedback,
       likes: length(likes),
       dislikes: length(dislikes),
       open_report_count: Accounts.count_account_reports!(false, actor: actor)
     )}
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
      <.page_head title="What people say about Outside">
        {@likes} like it, {@dislikes} don’t
      </.page_head>

      <ul :if={@feedback != []} class="panel row-list">
        <li :for={%{user: user} = answer <- @feedback} class="outside-answer">
          <p>
            <strong>{user.display_name}</strong>
            {if answer.likes, do: "likes it", else: "doesn’t like it"}
            <span class="muted">{Calendar.strftime(answer.updated_at, "%b %-d, %Y")}</span>
          </p>
          <p :if={answer.words}>{answer.words}</p>
        </li>
      </ul>
    </Layouts.app>
    """
  end
end
