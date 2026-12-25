defmodule HuddlzWeb.DiscoveryIndexingTest do
  use HuddlzWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  test "empty filtered huddlz discovery sends X-Robots-Tag without a robots meta tag and keeps canonical",
       %{conn: conn} do
    owner = generate(user())
    group = generate(group(actor: owner, is_public: true))

    generate(
      huddl(
        group_id: group.id,
        actor: owner,
        title: "Austin Virtual Meetup",
        event_type: :virtual,
        virtual_link: "https://example.test/join"
      )
    )

    for path <- [
          "/discover?q=Board+games&event_type=hybrid&date_filter=this_week",
          "/discover?event_type=hybrid",
          "/discover?date_filter=past",
          "/discover?event_type=in_person&location=London&lat=51.5074&lng=-0.1278&time_zone=Europe%2FLondon&distance=25"
        ] do
      resp = get(conn, path)
      html = html_response(resp, 200)
      doc = Floki.parse_document!(html)

      assert get_resp_header(resp, "x-robots-tag") == ["noindex"],
             "Expected X-Robots-Tag: noindex for #{path}"

      assert Floki.find(doc, "head meta[name='robots']") == []
      assert html =~ "Nothing matches those filters"

      [canonical] = Floki.attribute(doc, "head link[rel=canonical]", "href")
      assert URI.parse(canonical).path == "/discover"

      assert URI.decode_query(URI.parse(canonical).query || "") ==
               URI.decode_query(URI.parse(path).query || "")

      assert Floki.attribute(doc, "head meta[property='og:url']", "content") == [canonical]
    end
  end

  test "empty filtered groups discovery sends X-Robots-Tag for group narrowing filters", %{
    conn: conn
  } do
    owner = generate(user())

    group =
      generate(
        group(
          actor: owner,
          is_public: true,
          name: "Austin Builders",
          location: "Austin, TX",
          latitude: 30.2672,
          longitude: -97.7431
        )
      )

    for path <- [
          "/discover?date_filter=this_month&event_type=virtual&q=Book+clubs&scope=groups",
          "/discover?scope=groups&location=London&lat=51.5074&lng=-0.1278&time_zone=Europe%2FLondon&distance=25"
        ] do
      resp = get(conn, path)
      html = html_response(resp, 200)
      doc = Floki.parse_document!(html)

      assert get_resp_header(resp, "x-robots-tag") == ["noindex"],
             "Expected X-Robots-Tag: noindex for #{path}"

      assert Floki.find(doc, "head meta[name='robots']") == []
      assert html =~ "No groups found"

      [canonical] = Floki.attribute(doc, "head link[rel=canonical]", "href")

      assert URI.decode_query(URI.parse(canonical).query || "") ==
               URI.decode_query(URI.parse(path).query || "")
    end

    populated_resp =
      get(conn, "/discover?scope=groups&q=" <> URI.encode_www_form(to_string(group.name)))

    doc = Floki.parse_document!(html_response(populated_resp, 200))
    assert "/groups/#{group.slug}" in Floki.attribute(doc, "a", "href")
    assert get_resp_header(populated_resp, "x-robots-tag") == []
  end

  test "a failed group location search does not mark discovery as empty for indexing", %{
    conn: conn
  } do
    response =
      get(conn, "/discover?scope=groups&location=London&lat=91&lng=0&time_zone=Europe%2FLondon")

    assert html_response(response, 200) =~ "No groups found"
    assert get_resp_header(response, "x-robots-tag") == []
  end

  test "unfiltered and non-narrowing discovery variants stay indexable even when empty", %{
    conn: conn
  } do
    for path <- [
          "/discover",
          "/discover?scope=huddlz",
          "/discover?scope=groups",
          "/discover?sort=newest",
          "/discover?date_filter=upcoming",
          "/discover?date_filter=all",
          "/discover?q=",
          "/discover?cleared=1",
          "/discover?utm_source=newsletter",
          "/discover?scope=groups&event_type=virtual&date_filter=this_month&sort=newest"
        ] do
      resp = get(conn, path)
      html = html_response(resp, 200)
      doc = Floki.parse_document!(html)

      assert get_resp_header(resp, "x-robots-tag") == [],
             "Expected #{path} to remain indexable"

      assert Floki.find(doc, "head meta[name='robots']") == []
    end
  end

  test "pagination and auth redirects keep working and apply noindex only on empty 200 pages", %{
    conn: conn
  } do
    owner = generate(user())
    group = generate(group(actor: owner, is_public: true))

    generate(
      huddl(
        group_id: group.id,
        actor: owner,
        title: "Paginated Meetup",
        event_type: :virtual,
        virtual_link: "https://example.test/join"
      )
    )

    populated_overflow = get(conn, "/discover?q=Paginated&page=999")
    assert redirected_to(populated_overflow) == "/discover?q=Paginated"
    assert get_resp_header(populated_overflow, "x-robots-tag") == []

    populated_page = get(conn, redirected_to(populated_overflow))
    assert html_response(populated_page, 200) =~ "Paginated Meetup"
    assert get_resp_header(populated_page, "x-robots-tag") == []

    empty_overflow = get(conn, "/discover?q=Board+games&page=2")
    assert redirected_to(empty_overflow) == "/discover?q=Board+games"
    assert get_resp_header(empty_overflow, "x-robots-tag") == []

    empty_page = get(conn, redirected_to(empty_overflow))
    assert html_response(empty_page, 200) =~ "Nothing matches those filters"
    assert get_resp_header(empty_page, "x-robots-tag") == ["noindex"]

    auth_redirect = get(conn, "/discover?yours=hosting")
    assert redirected_to(auth_redirect) =~ "/sign-in"
    assert get_resp_header(auth_redirect, "x-robots-tag") == []

    sign_in_page = get(conn, redirected_to(auth_redirect))
    assert html_response(sign_in_page, 200)
    assert get_resp_header(sign_in_page, "x-robots-tag") == ["noindex"]
  end

  test "signed-in users do not receive noindex on empty personal or home-location discovery", %{
    conn: conn
  } do
    user = generate(user(role: :user))

    user
    |> Ash.Changeset.for_update(
      :update_home_location,
      %{
        home_location: "London, UK",
        home_latitude: 51.5074,
        home_longitude: -0.1278,
        home_time_zone: "Europe/London"
      },
      actor: user
    )
    |> Ash.update!()

    authed_conn = login(conn, user)

    for path <- ["/discover", "/discover?q=Board+games", "/discover?yours=hosting"] do
      resp = get(authed_conn, path)
      assert html_response(resp, 200)
      assert get_resp_header(resp, "x-robots-tag") == []
    end
  end

  test "live navigation loading defaults and clearing filters avoid sticky noindex", %{conn: conn} do
    owner = generate(user())
    group = generate(group(actor: owner, is_public: true))

    huddl =
      generate(
        huddl(
          group_id: group.id,
          actor: owner,
          title: "Async Discovery Meetup",
          event_type: :virtual,
          virtual_link: "https://example.test/join"
        )
      )

    # Live navigation starts with empty loading defaults before the async search finishes.
    {:ok, live_nav_view, loading_html} =
      conn
      |> put_connect_params(%{"_live_referer" => "http://localhost/"})
      |> live("/discover?q=Async")

    assert loading_html =~ "grid-skeleton"

    populated_html = render_async(live_nav_view, 5_000)
    assert populated_html =~ huddl.title

    # Starting on an empty filtered page never puts a sticky robots meta tag in the head,
    # and clearing filters recovers the populated results normally.
    empty_path = "/discover?q=Board+games&event_type=hybrid&date_filter=this_week"
    initial_resp = get(conn, empty_path)
    assert get_resp_header(initial_resp, "x-robots-tag") == ["noindex"]

    assert Floki.find(
             Floki.parse_document!(html_response(initial_resp, 200)),
             "meta[name='robots']"
           ) == []

    {:ok, view, empty_html} = live(conn, empty_path)
    assert empty_html =~ "Nothing matches those filters"

    cleared_html = view |> element("button", "Clear filters") |> render_click()
    assert cleared_html =~ huddl.title
  end
end
