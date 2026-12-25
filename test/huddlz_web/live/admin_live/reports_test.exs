defmodule HuddlzWeb.AdminLive.ReportsTest do
  use HuddlzWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Huddlz.Accounts.User

  test "from a report an account can only be suspended", %{conn: conn} do
    admin = generate(user(role: :admin))
    person = generate(user(role: :user, display_name: "Riley Reported"))
    {:ok, view, _html} = conn |> login(admin) |> live(~p"/admin/reports")

    for action <- ["make_admin", "remove_admin", "restore"] do
      html = render_click(view, "open_action", %{"id" => person.id, "action" => action})
      assert html =~ "Suspend Riley Reported?"
    end

    view
    |> form("#account-action-form", form: %{reason: "Sent the same link to every member."})
    |> render_submit()

    person = Ash.get!(User, person.id, authorize?: false)
    assert person.role == :user
    assert person.suspended_at
  end
end
