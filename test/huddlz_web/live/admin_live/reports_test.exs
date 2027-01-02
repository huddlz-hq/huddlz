defmodule HuddlzWeb.AdminLive.ReportsTest do
  use HuddlzWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Huddlz.Accounts
  alias Huddlz.Accounts.{AccountReport, User}
  alias Huddlz.Communities.HuddlMessage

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

  describe "with several people reported" do
    setup %{conn: conn} do
      [riley, sam] = for name <- ["Riley", "Sam"], do: generate(user(display_name: name))
      reported(riley, :threat, "Knows where I park")
      oldest = reported(sam, :spam, "Sells coins")
      reported(riley, :spam, "Sells sofas")
      %{conn: login(conn, generate(user(role: :admin))), riley: riley, sam: sam, oldest: oldest}
    end

    test "threats come first, and the badge counts people", ctx do
      {:ok, _view, html} = live(ctx.conn, ~p"/admin/reports")

      assert [riley, sam] =
               html
               |> LazyHTML.from_document()
               |> LazyHTML.query(".member-row")
               |> Enum.map(&LazyHTML.text/1)

      assert riley =~ "Knows where I park"
      assert sam =~ "Sells coins"

      assert html
             |> LazyHTML.from_document()
             |> LazyHTML.query(".sb-sub-count")
             |> LazyHTML.text() =~ "2"
    end

    test "the reason for a suspension starts as what was reported", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/admin/reports")
      render_click(view, "open_action", %{"id" => ctx.riley.id})
      view |> form("#account-action-form") |> render_submit()

      assert %{suspension_reason: "Threat or safety"} =
               Ash.get!(User, ctx.riley.id, authorize?: false)
    end

    test "what comes in while the page is open isn't marked handled unseen", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/admin/reports")
      # Later than any reload, which someone else's news can bring at any time.
      soon = DateTime.add(DateTime.utc_now(), 1, :minute)
      reported(ctx.riley, :threat, "Is outside my house", soon)
      html = render_click(view, "mark_handled", %{"id" => ctx.riley.id})

      assert html =~ "Is outside my house"
      refute html =~ "Knows where I park"
    end

    test "a card starts with a few of many, and shows the rest when asked", ctx do
      for n <- 1..60, do: reported(ctx.sam, :other, "Number #{n}")
      {:ok, view, _html} = live(ctx.conn, ~p"/admin/reports")
      refute render_click(view, "review", %{"id" => ctx.sam.id}) =~ "Sells coins"

      view |> element("button", "Show more") |> render_click()
      html = view |> element("button", "Show more") |> render_click()
      assert html =~ "Sells coins"
      refute html =~ "Show more"

      render_click(view, "mark_handled", %{"id" => ctx.sam.id})

      assert [_only_rileys] =
               Accounts.list_account_reports!(false,
                 authorize?: false,
                 query: [distinct: :reported_user_id]
               )
    end

    test "the news of a report shows that report, however many there are", ctx do
      for n <- 1..5, do: reported(ctx.sam, :other, "Number #{n}")
      {:ok, view, html} = live(ctx.conn, ~p"/admin/reports?review=#{ctx.oldest.id}")

      assert html =~ "Sells coins"
      refute html =~ "Number 1"
      html = view |> element("button", "Show more") |> render_click()
      assert html =~ "Number 1"
      refute html =~ "Show more"

      Accounts.suspend_user!(ctx.sam, "Spam", actor: generate(user(role: :admin)))
      {:ok, _view, html} = live(ctx.conn, ~p"/admin/reports?review=#{ctx.oldest.id}")
      assert html =~ "Sells coins"
    end
  end

  test "handling the reports that paused a chat brings the messages back at once", %{conn: conn} do
    owner = generate(user())
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    huddl = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))
    sam = generate(user())
    Ash.Seed.seed!(HuddlMessage, %{huddl_id: huddl.id, author_id: sam.id, body: "Soup's on"})
    for n <- 1..3, do: reported(sam, :other, "Number #{n}")

    {:ok, chat, html} =
      conn |> login(owner) |> live(~p"/groups/#{group.slug}/huddlz/#{huddl.id}")

    refute html =~ "Soup&#39;s on"

    {:ok, view, _html} =
      conn |> login(generate(user(role: :admin))) |> live(~p"/admin/reports")

    assert render_click(view, "review", %{"id" => sam.id}) =~ "brings their chat messages back"
    render_click(view, "mark_handled", %{"id" => sam.id})
    assert render(chat) =~ "Soup&#39;s on"
  end

  defp reported(person, reason, details, at \\ DateTime.utc_now()) do
    Ash.Seed.seed!(AccountReport, %{
      reported_user_id: person.id,
      reporter_id: generate(user()).id,
      reason: reason,
      details: details,
      inserted_at: at,
      expires_at: DateTime.add(DateTime.utc_now(), 1, :day)
    })
  end
end
