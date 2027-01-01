defmodule HuddlzWeb.ErrorContextTest do
  @moduledoc """
  `HuddlzWeb.ErrorContext` fetches the browser session ahead of the router only
  for browser requests that accept HTML. Bearer-authenticated API surfaces
  (`/api`, `/gql`, `/mcp`, `/ws`) and `/healthz` must never touch the session
  store, regardless of path spelling or `Accept` header.
  """

  use HuddlzWeb.ConnCase, async: true
  use Mimic

  alias AshAuthentication.Jwt
  alias AshPostgres.DataLayer
  alias Huddlz.Accounts
  alias HuddlzWeb.ErrorContext

  @origin "http://www.example.com"
  @session_cookie "_huddlz_test_session"

  @html_accept_headers [
    nil,
    "*/*",
    "text/html",
    "text/html,application/json;q=0.9,*/*;q=0.8"
  ]

  @non_html_accept_headers [
    "application/json",
    "application/vnd.api+json"
  ]

  defmodule SpySessionStore do
    @moduledoc false
    @behaviour Plug.Session.Store

    @impl true
    def init(opts), do: opts

    @impl true
    def get(_conn, cookie, opts) do
      send(opts[:test_pid], {:session_store_get, cookie})
      {cookie, opts[:session] || %{}}
    end

    @impl true
    def put(_conn, sid, _data, _opts), do: sid

    @impl true
    def delete(_conn, _sid, _opts), do: :ok
  end

  setup do
    person = generate(user())
    {:ok, token, _claims} = Jwt.token_for_user(person, %{}, domain: Accounts)

    %{person: person, token: token, session: %{"user_token" => token}}
  end

  describe "non-browser paths" do
    for path <- [
          "/api/json/group_members/join",
          "//api/json/group_members/join",
          "/api//json/group_members/join",
          "/%61pi/json/group_members/join",
          "/api/auth/me",
          "//api/auth/me",
          "/api//auth/me",
          "/%61pi/auth/me",
          "/gql",
          "//gql",
          "/gql/",
          "/gql//",
          "/%67ql",
          "/mcp",
          "//mcp",
          "/mcp/",
          "/%6Dcp",
          "/ws/gql",
          "//ws/gql",
          "/%77s/gql",
          "/healthz",
          "//healthz",
          "/healthz/",
          "/%68ealthz"
        ] do
      test "never fetches the session or consults the session store for #{path}", %{
        session: session
      } do
        for accept <- @html_accept_headers ++ @non_html_accept_headers do
          conn = call_error_context(unquote(path), accept, session)

          refute_received {:session_store_get, _}
          assert_session_not_fetched(conn)
          assert conn.assigns[:current_user] == nil
          assert conn.private[:session_token_before_load] == nil
          assert conn.assigns[:error_request_path] == conn.request_path
        end
      end
    end
  end

  describe "browser paths" do
    for path <- [
          "/",
          "/agenda",
          "/groups/example",
          "/does-not-exist",
          "/api-docs",
          "/healthz/extra"
        ] do
      test "fetches the session and loads the signed-in person for #{path} with HTML-compatible Accept",
           %{person: person, token: token, session: session} do
        for accept <- @html_accept_headers do
          conn = call_error_context(unquote(path), accept, session)

          assert_received {:session_store_get, "test-sid"}
          assert get_session(conn, :user_token) == token
          assert conn.assigns.current_user.id == person.id
          assert conn.private[:session_token_before_load] == token
          assert conn.assigns[:error_request_path] == conn.request_path
        end
      end
    end

    for path <- ["/", "/agenda", "/does-not-exist"] do
      test "skips the session store for #{path} when Accept excludes HTML", %{session: session} do
        for accept <- @non_html_accept_headers do
          conn = call_error_context(unquote(path), accept, session)

          refute_received {:session_store_get, _}
          assert_session_not_fetched(conn)
          assert conn.assigns[:current_user] == nil
          assert conn.private[:session_token_before_load] == nil
          assert conn.assigns[:error_request_path] == conn.request_path
        end
      end
    end
  end

  describe "when the database does not answer" do
    # A first page, so that the next one comes with the cookie a browser has.
    setup %{person: person}, do: %{conn: build_conn() |> login(person) |> get("/agenda")}

    test "one failed lookup signs nobody out", %{conn: conn} do
      DataLayer
      |> stub(:run_query, &Mimic.call_original(DataLayer, :run_query, [&1, &2]))
      |> expect(:run_query, fn _query, _resource ->
        {:error, DBConnection.ConnectionError.exception("connection temporarily unavailable")}
      end)

      conn = get(conn, "/agenda")

      assert html_response(conn, 200)
      assert get_session(conn, :user_token)
    end

    test "an outage shows the error page and keeps the sign-in", %{conn: conn} do
      {500, headers, body} =
        without_database(fn -> assert_error_sent(500, fn -> get(conn, "/agenda") end) end)

      assert body |> Floki.parse_document!() |> Floki.find(~s(a[href="/agenda"])) |> Floki.text() =~
               "Try this page again"

      refute List.keymember?(headers, "set-cookie", 0)
    end
  end

  # A process the test's own connection does not reach.
  defp without_database(request) do
    fn ->
      Process.delete(:"$callers")
      request.()
    end
    |> Task.async()
    |> Task.await()
  end

  defp call_error_context(path, accept, session) do
    session_opts =
      Plug.Session.init(
        store: SpySessionStore,
        key: @session_cookie,
        test_pid: self(),
        session: session
      )

    :get
    |> Plug.Test.conn(@origin <> path)
    |> put_private(:phoenix_endpoint, HuddlzWeb.Endpoint)
    |> put_req_cookie(@session_cookie, "test-sid")
    |> accepting(accept)
    |> Plug.Session.call(session_opts)
    |> ErrorContext.call([])
  end

  defp accepting(conn, nil), do: conn
  defp accepting(conn, accept), do: put_req_header(conn, "accept", accept)

  defp assert_session_not_fetched(conn) do
    assert_raise ArgumentError, ~r/session not fetched/, fn ->
      get_session(conn)
    end
  end
end
