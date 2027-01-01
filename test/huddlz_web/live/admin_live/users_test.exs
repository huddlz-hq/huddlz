defmodule HuddlzWeb.AdminLive.UsersTest do
  use HuddlzWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Huddlz.Accounts.User

  @admin_email "admin_user@example.com"
  @regular_email "regular_user@example.com"
  @verified_email "verified_user@example.com"

  setup do
    admin_user =
      Ash.Seed.seed!(User, %{
        email: @admin_email,
        role: :admin,
        display_name: "Admin User",
        confirmed_at: DateTime.utc_now()
      })

    regular_user =
      Ash.Seed.seed!(User, %{
        email: @regular_email,
        role: :user,
        display_name: "Regular User",
        confirmed_at: DateTime.utc_now()
      })

    verified_user =
      Ash.Seed.seed!(User, %{
        email: @verified_email,
        role: :user,
        display_name: "Verified User",
        confirmed_at: DateTime.utc_now()
      })

    %{admin_user: admin_user, regular_user: regular_user, verified_user: verified_user}
  end

  describe "admin panel access" do
    test "redirects if user is not logged in", %{conn: conn} do
      conn
      |> visit(~p"/admin/users")
      |> assert_path(~p"/sign-in")
    end

    test "redirects if user is a non-admin user", %{conn: conn, regular_user: regular_user} do
      conn = login(conn, regular_user)

      assert {:error,
              {:redirect,
               %{
                 to: "/agenda",
                 flash: %{"error" => "You don't have access to the admin area."}
               }}} = live(conn, ~p"/admin/users")

      # The denied request must not clear the authenticated session.
      assert {:ok, _view, _html} = live(conn, ~p"/profile")
    end

    test "redirects all non-admin users", %{conn: conn, verified_user: verified_user} do
      conn
      |> login(verified_user)
      |> visit(~p"/admin/users")
      |> assert_path(~p"/agenda")
      |> assert_has("div[role='alert']", text: "You don't have access to the admin area.")
    end

    test "renders the roster for admin users", %{conn: conn, admin_user: admin_user} do
      conn
      |> login(admin_user)
      |> visit(~p"/admin/users")
      |> assert_has("h1", text: "Users")
      |> assert_has("section[aria-labelledby='role-admins-heading']", text: "Admin User")
      |> assert_has("section[aria-labelledby='role-people-heading']", text: "Regular User")
    end
  end

  describe "admin panel functionality" do
    setup %{conn: conn, admin_user: admin_user} do
      %{admin_conn: login(conn, admin_user)}
    end

    test "has a search form", %{admin_conn: conn} do
      conn
      |> visit(~p"/admin/users")
      |> assert_has("form[phx-submit=search]")
      |> assert_has("input[name=query]")
      |> assert_has("button[type=submit]", text: "Search")
    end

    test "lists every account with its email", %{
      admin_conn: conn,
      regular_user: regular_user,
      verified_user: verified_user
    } do
      conn
      |> visit(~p"/admin/users")
      |> assert_has(".member-row", text: to_string(regular_user.email))
      |> assert_has(".member-row", text: regular_user.display_name)
      |> assert_has(".member-row", text: to_string(verified_user.email))
    end

    test "narrows the list by email", %{admin_conn: conn, regular_user: regular_user} do
      conn
      |> visit(~p"/admin/users")
      |> fill_in("Search by name or email", with: "regular_user")
      |> click_button("Search")
      |> assert_has(".member-row", text: regular_user.display_name)
      |> refute_has(".member-row", text: "Verified User")
      |> click_button("Clear")
      |> assert_has(".member-row", text: "Verified User")
    end

    test "says when nobody matches", %{admin_conn: conn} do
      conn
      |> visit(~p"/admin/users")
      |> fill_in("Search by name or email", with: "nobody@nowhere.example")
      |> click_button("Search")
      |> assert_has("*", text: "No accounts match.")
    end

    test "changes a role from the row menu", %{admin_conn: conn, regular_user: regular_user} do
      conn
      |> visit(~p"/admin/users")
      |> within("[role='menu'][aria-label='Options for Regular User']", fn session ->
        click_button(session, "Make an administrator")
      end)
      |> within("[role='dialog']", &click_button(&1, "Make an administrator"))
      |> assert_has("*", text: "Role updated.")
      |> assert_has("section[aria-labelledby='role-admins-heading']", text: "Regular User")

      assert Ash.get!(User, regular_user.id, authorize?: false).role == :admin
    end

    test "offers no menu for the signed-in administrator", %{admin_conn: conn} do
      conn
      |> visit(~p"/admin/users")
      |> refute_has("[role='menu'][aria-label='Options for Admin User']")
    end
  end

  describe "pages" do
    setup %{conn: conn, admin_user: admin_user} do
      for n <- 1..48, do: generate(user(display_name: "Person #{n}"))

      %{conn: login(conn, admin_user)}
    end

    test "counts everyone in the headings, not only this page", %{conn: conn} do
      conn
      |> visit(~p"/admin/users")
      |> assert_has("section[aria-labelledby='role-admins-heading'] .count",
        text: "1",
        exact: true
      )
      |> assert_has("section[aria-labelledby='role-people-heading'] .count",
        text: "50",
        exact: true
      )
    end

    test "shows the last page when the address asks for one past it", %{conn: conn} do
      conn
      |> visit(~p"/admin/users?page=9")
      |> assert_has(".member-row", count: 1)
      |> assert_has(".member-row", text: "Verified User")
    end

    test "falls back to the page before when the last one empties", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/admin/users?page=2")
      render_click(view, "open_action", %{"id" => ctx.verified_user.id, "action" => "suspend"})

      html = render_click(view, "confirm_action", %{"form" => %{"reason" => "Spam"}})

      assert html =~ "Verified User is suspended"
      assert html =~ "Regular User"
      refute html =~ "No accounts match."
    end

    test "keeps the search from page to page", %{conn: conn} do
      conn
      |> visit(~p"/admin/users?q=@")
      |> click_link("Next")
      |> assert_path(~p"/admin/users", query_params: %{"q" => "@", "page" => "2"})
      |> assert_has("input[name=query][value='@']")
    end
  end

  # A page authorizes when it mounts, and then keeps the account it loaded.
  # The admin policies read the role off that account, so an open page asks
  # the database again before each thing an administrator does.
  describe "an open page whose administrator has lost the role" do
    setup %{conn: conn, admin_user: admin_user} do
      {:ok, view, _html} = conn |> login(admin_user) |> live(~p"/admin/users")
      %{view: view}
    end

    @refusal {:error, {:redirect, %{to: "/agenda"}}}

    test "cannot promote anyone", %{view: view, admin_user: admin, regular_user: person} do
      Ash.Seed.update!(admin, %{role: :user})

      assert @refusal =
               render_click(view, "open_action", %{"id" => person.id, "action" => "make_admin"})

      assert Ash.get!(User, person.id, authorize?: false).role == :user
    end

    test "cannot confirm an action it had already opened", ctx do
      %{view: view, admin_user: admin, regular_user: person} = ctx
      render_click(view, "open_action", %{"id" => person.id, "action" => "make_admin"})

      Ash.Seed.update!(admin, %{role: :user})

      assert @refusal = render_click(view, "confirm_action", %{})
      assert Ash.get!(User, person.id, authorize?: false).role == :user
    end

    test "cannot suspend anyone", %{view: view, admin_user: admin, regular_user: person} do
      render_click(view, "open_action", %{"id" => person.id, "action" => "suspend"})

      Ash.Seed.update!(admin, %{role: :user})

      assert @refusal = render_click(view, "confirm_action", %{"form" => %{"reason" => "Spam"}})
      refute Ash.get!(User, person.id, authorize?: false).suspended_at
    end

    test "cannot look anyone up", %{view: view, admin_user: admin} do
      Ash.Seed.update!(admin, %{role: :user})

      assert @refusal = render_patch(view, ~p"/admin/users?q=example")
    end

    test "cannot work the report queue", %{conn: conn, admin_user: admin} do
      {:ok, view, _html} = conn |> login(admin) |> live(~p"/admin/reports")

      Ash.Seed.update!(admin, %{role: :user})

      assert @refusal = render_click(view, "review", %{})
    end
  end
end
