defmodule HuddlzWeb.OutsideMapController do
  @moduledoc """
  The maps Outside folds its paper from. One never changes once it is made, so
  a browser keeps it.
  """
  use HuddlzWeb, :controller

  alias Huddlz.Outside

  def area(conn, %{"id" => id}), do: send_map(conn, Outside.get_area_map(id))
  def neighborhood(conn, %{"id" => id}), do: send_map(conn, Outside.get_neighborhood_map(id))

  defp send_map(conn, {:ok, %{map: map}}) do
    conn
    |> put_resp_content_type("application/json")
    |> put_resp_header("cache-control", "public, max-age=31536000, immutable")
    |> put_resp_header("vary", "accept-encoding")
    |> send_packed(map)
  end

  defp send_map(conn, {:error, _not_found}), do: send_resp(conn, 404, "Not found")

  defp send_packed(conn, map) do
    if conn |> get_req_header("accept-encoding") |> Enum.any?(&(&1 =~ "gzip")),
      do: conn |> put_resp_header("content-encoding", "gzip") |> send_resp(200, map),
      else: send_resp(conn, 200, :zlib.gunzip(map))
  end
end
