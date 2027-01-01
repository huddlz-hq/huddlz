defmodule HuddlzWeb.ErrorContext do
  @moduledoc """
  Captures the small amount of safe browser context needed by static error pages.

  This plug runs before the router so an unknown route can still distinguish an
  authenticated browser session from a signed-out request. The JSON API,
  GraphQL and MCP authenticate from the Authorization header alone, so their
  paths never have the session loaded here.

  The path is judged as the router will match it: on `path_info`, which has no
  empty segments, with each segment decoded.
  """

  import Plug.Conn

  alias AshAuthentication.Phoenix.Plug, as: AuthenticationPlug
  alias Plug.Conn.WrapperError

  @non_browser_roots ~w(api gql mcp ws uploads)

  @spec init(keyword()) :: keyword()
  def init(opts), do: opts

  @spec call(Plug.Conn.t(), keyword()) :: Plug.Conn.t()
  def call(conn, _opts) do
    retry_path =
      if HuddlzWeb.RequestPath.token_route(conn), do: :current_url, else: conn.request_path

    conn = assign(conn, :error_request_path, retry_path)

    if browser_request?(conn) do
      conn
      |> fetch_session()
      |> HuddlzWeb.RejectSuspended.remember_session_token()
      |> load_signed_in()
      # A viewing credential names nobody outside its own viewing, here as on
      # every routed page.
      |> HuddlzWeb.BrowserSession.call([])
    else
      conn
    end
  end

  # The loader takes a lookup that failed for a session that ended, and removes
  # it. So before it signs anyone out, the database has to answer: while it
  # can't, this raises, and the session stays as it was. The error carries the
  # conn, so that its page can lead back to the address they asked for.
  defp load_signed_in(conn) do
    loaded = AuthenticationPlug.load_from_session(conn, [])

    if loaded.assigns.current_user || is_nil(get_session(conn, :user_token)) do
      loaded
    else
      Huddlz.Repo.query!("SELECT 1")
      AuthenticationPlug.load_from_session(conn, [])
    end
  rescue
    error -> WrapperError.reraise(conn, :error, error, __STACKTRACE__)
  end

  defp browser_request?(conn) do
    browser_path?(conn.path_info) and accepts_html?(get_req_header(conn, "accept"))
  end

  defp browser_path?([segment]), do: URI.decode(segment) not in ["healthz" | @non_browser_roots]
  defp browser_path?([root | _rest]), do: URI.decode(root) not in @non_browser_roots
  defp browser_path?([]), do: true

  defp accepts_html?([]), do: true

  defp accepts_html?(headers) do
    Enum.any?(headers, fn header ->
      String.contains?(header, "text/html") or String.contains?(header, "*/*")
    end)
  end
end
