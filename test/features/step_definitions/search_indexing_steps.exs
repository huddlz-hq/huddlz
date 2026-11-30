defmodule SearchIndexingSteps do
  use Cucumber.StepDefinition
  import ExUnit.Assertions
  import Phoenix.ConnTest
  import Plug.Conn, only: [get_resp_header: 2]
  @endpoint HuddlzWeb.Endpoint

  step "a crawler visits account access pages with and without a return destination", context do
    responses =
      for path <- ["/sign-in", "/register", "/reset", "/account-suspended"],
          query <- ["", "?return_to=%2Fgroups%2Fcode-and-coffee"] do
        conn = get(build_conn(), path <> query)
        assert html_response(conn, 200)
        conn
      end

    {:ok, Map.put(context, :account_access_responses, responses)}
  end

  step "each account access response asks search engines not to index it", context do
    for conn <- context.account_access_responses do
      assert get_resp_header(conn, "x-robots-tag") == ["noindex"],
             "Expected a search exclusion for #{conn.request_path}?#{conn.query_string}"
    end

    :ok
  end

  step "public discovery, group and huddl pages still allow indexing", context do
    group_path = "/groups/#{context.sitemap_group.slug}"

    for path <- [
          "/",
          "/discover",
          "/discover?scope=groups",
          group_path,
          "#{group_path}/huddlz/#{context.sitemap_huddl.id}"
        ] do
      conn = get(build_conn(), path)
      assert html_response(conn, 200)
      assert get_resp_header(conn, "x-robots-tag") == []
    end

    :ok
  end

  step "a crawler visits a filtered huddlz discovery page with no matches", context do
    path = "/discover?q=Board+games&event_type=hybrid&date_filter=this_week"
    conn = get(build_conn(), path)
    html = html_response(conn, 200)

    {:ok,
     Map.merge(context, %{
       empty_discovery_conn: conn,
       empty_discovery_html: html,
       empty_discovery_path: path
     })}
  end

  step "the empty discovery response asks search engines not to index it", context do
    conn = context.empty_discovery_conn
    doc = Floki.parse_document!(context.empty_discovery_html)

    assert get_resp_header(conn, "x-robots-tag") == ["noindex"],
           "Expected a search exclusion for #{context.empty_discovery_path}"

    assert Floki.find(doc, "head meta[name='robots']") == []

    [canonical] = Floki.attribute(doc, "head link[rel=canonical]", "href")
    assert URI.parse(canonical).path == "/discover"

    assert URI.decode_query(URI.parse(canonical).query || "") ==
             URI.decode_query(URI.parse(context.empty_discovery_path).query || "")

    :ok
  end

  step "matching filtered huddlz discovery and unfiltered discovery still allow indexing",
       context do
    matching_path = "/discover?q=" <> URI.encode_www_form(context.sitemap_huddl.title)

    for path <- [matching_path, "/discover"] do
      conn = get(build_conn(), path)
      html = html_response(conn, 200)
      doc = Floki.parse_document!(html)

      assert get_resp_header(conn, "x-robots-tag") == [],
             "Expected #{path} to remain indexable"

      assert Floki.find(doc, "head meta[name='robots']") == []
      detail_path = "/groups/#{context.sitemap_group.slug}/huddlz/#{context.sitemap_huddl.id}"
      assert detail_path in Floki.attribute(doc, "a", "href")
    end

    :ok
  end

  step "a crawler visits a filtered groups discovery page with no matches", context do
    path = "/discover?date_filter=this_month&event_type=virtual&q=Book+clubs&scope=groups"
    conn = get(build_conn(), path)
    html = html_response(conn, 200)

    {:ok,
     Map.merge(context, %{
       empty_discovery_conn: conn,
       empty_discovery_html: html,
       empty_discovery_path: path
     })}
  end

  step "matching filtered groups discovery and unfiltered groups discovery still allow indexing",
       context do
    matching_path =
      "/discover?scope=groups&q=" <> URI.encode_www_form(to_string(context.sitemap_group.name))

    for path <- [matching_path, "/discover?scope=groups"] do
      conn = get(build_conn(), path)
      html = html_response(conn, 200)
      doc = Floki.parse_document!(html)

      assert get_resp_header(conn, "x-robots-tag") == [],
             "Expected #{path} to remain indexable"

      assert Floki.find(doc, "head meta[name='robots']") == []
      assert "/groups/#{context.sitemap_group.slug}" in Floki.attribute(doc, "a", "href")
    end

    :ok
  end

  step "a crawler visits unfiltered huddlz and groups discovery with no public listings",
       context do
    responses =
      for path <- ["/discover", "/discover?scope=groups"] do
        conn = get(build_conn(), path)
        html = html_response(conn, 200)
        {path, conn, html}
      end

    {:ok, Map.put(context, :unfiltered_discovery_responses, responses)}
  end

  step "each unfiltered discovery response still allows indexing", context do
    for {path, conn, html} <- context.unfiltered_discovery_responses do
      doc = Floki.parse_document!(html)

      assert get_resp_header(conn, "x-robots-tag") == [],
             "Expected #{path} to remain indexable even when empty"

      assert Floki.find(doc, "head meta[name='robots']") == []
    end

    :ok
  end
end
