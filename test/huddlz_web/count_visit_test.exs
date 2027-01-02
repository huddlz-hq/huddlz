defmodule HuddlzWeb.CountVisitTest do
  @moduledoc "Who counts as a visitor to Outside and Discover, and what of theirs."
  use HuddlzWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Huddlz.Outside

  setup do
    owner = generate(user())
    group = generate(group(is_public: true, actor: owner))
    huddl = generate(huddl_at_location(group_id: group.id, creator_id: owner.id))
    %{path: "/groups/#{group.slug}/huddlz/#{huddl.id}", person: generate(user())}
  end

  defp usage(period \\ "30d"),
    do: Outside.usage!(period, actor: generate(user(role: :admin)))

  defp from(conn, page),
    do: put_connect_params(conn, %{"_live_referer" => "http://localhost#{page}"})

  test "someone counts once a day on each page", %{conn: conn, person: person} do
    conn = login(conn, person)
    for path <- ["/outside", "/outside", "/discover"], do: {:ok, _, _} = live(conn, path)

    assert %{outside: %{visits: 1, people: 1}, discover: %{visits: 1, people: 1}} = usage()
  end

  test "visitors without an account count, and can't be told apart tomorrow", %{conn: conn} do
    browser = get(conn, "/")
    for _ <- 1..2, do: {:ok, _, _} = browser |> recycle() |> live("/outside")
    assert %{outside: %{visits: 1, people: 0}} = usage()

    {:ok, _, _} = live(conn, "/outside")
    assert %{outside: %{visits: 2, people: 0}} = usage()

    token = get_session(browser, "_csrf_token")
    visits = Ash.read!(Outside.Visit, authorize?: false)
    refute Enum.any?(visits, &(&1.visitor =~ token or &1.user_id))
  end

  test "a page that was asked for and never connected is a crawler", %{conn: conn} do
    assert conn |> get("/outside") |> html_response(200)
    assert %{outside: %{visits: 0}} = usage()
  end

  test "administrators don't count, as themselves or viewing as someone", context do
    %{conn: conn, person: person} = context
    admin = generate(user(role: :admin))
    conn = login(conn, admin)
    {:ok, _, _} = live(conn, "/outside")

    viewing = conn |> post(~p"/admin/impersonations/#{person.id}") |> recycle()
    {:ok, _, html} = live(viewing, "/outside")
    assert html =~ "Viewing huddlz as #{person.display_name}"

    assert %{outside: %{visits: 0}} = usage()
  end

  test "a huddl is opened from the page somebody was on right before", context do
    %{conn: conn, person: person, path: path} = context
    conn = login(conn, person)
    {:ok, _, _} = live(conn, "/outside")
    {:ok, _, _} = live(conn, path)
    {:ok, _, _} = conn |> from("/agenda") |> live(path)
    assert %{outside: %{opened: 0}, discover: %{opened: 0}} = usage()

    {:ok, view, _} = conn |> from("/outside?area=1") |> live(path)
    assert %{outside: %{opened: 1, rsvped: 0}} = usage()

    view |> element("button", "RSVP to this huddl") |> render_click()
    assert %{outside: %{visits: 1, opened: 1, rsvped: 1}, discover: %{visits: 0}} = usage()
  end

  test "only administrators read the figures", %{person: person} do
    for actor <- [nil, person],
        do: assert({:error, %Ash.Error.Forbidden{}} = Outside.usage("30d", actor: actor))
  end
end
