defmodule HuddlzWeb.Plugs.Maintenance do
  @moduledoc """
  Answers every page with "We'll be right back" while `MAINTENANCE_MODE` is on.

      fly secrets set MAINTENANCE_MODE=true
      fly secrets unset MAINTENANCE_MODE

  huddlz then starts without its database or background jobs, so nothing can
  change the data. See `Huddlz.Application`.
  """

  @behaviour Plug
  import Plug.Conn

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    if Application.get_env(:huddlz, :maintenance_mode), do: respond(conn), else: conn
  end

  # Fly sends visitors only to Machines that pass this check.
  defp respond(%{request_path: "/healthz"} = conn) do
    conn |> send_resp(200, "maintenance") |> halt()
  end

  defp respond(conn) do
    page = Phoenix.Template.render_to_string(HuddlzWeb.MaintenanceHTML, "page", "html", [])

    conn
    |> put_resp_header("retry-after", "300")
    |> put_resp_content_type("text/html")
    |> send_resp(503, page)
    |> halt()
  end
end
