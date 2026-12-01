defmodule HuddlzWeb.PictureController do
  use HuddlzWeb, :controller

  alias Huddlz.Storage
  alias Huddlz.Storage.PictureAccess

  def show(conn, %{"kind" => kind, "directory" => directory, "filename" => filename}) do
    actor = conn.assigns[:current_user]

    conn =
      conn
      |> put_resp_header("cache-control", "private, no-store")
      |> prepend_resp_headers([{"vary", "cookie, authorization"}])
      |> put_resp_header("x-content-type-options", "nosniff")
      |> put_resp_header("content-security-policy", "default-src 'none'; sandbox")

    case PictureAccess.resolve(kind, directory, filename, actor) do
      {:ok, path, type, access} when type in ["image/jpeg", "image/png", "image/webp"] ->
        serve(conn, path, type, access)

      _ ->
        send_resp(conn, 404, "")
    end
  end

  defp serve(conn, path, type, :public) do
    # Each upload gets a fresh key. Revalidate visibility before accepting
    # the cached copy, even if the visitor previously saw a public cover.
    etag = ~s("#{Base.url_encode64(:crypto.hash(:sha256, path), padding: false)}")

    conn =
      conn
      |> put_resp_header("etag", etag)
      |> put_resp_header("cache-control", "public, no-cache, must-revalidate")

    if etag in get_req_header(conn, "if-none-match"),
      do: send_resp(conn, 304, ""),
      else: send_picture(conn, path, type)
  end

  defp serve(conn, path, type, :private), do: send_picture(conn, path, type)

  defp send_picture(conn, path, type) do
    case Storage.read(path) do
      {:ok, bytes} -> conn |> put_resp_content_type(type, nil) |> send_resp(200, bytes)
      {:error, :enoent} -> unavailable(conn, 404)
      {:error, _reason} -> unavailable(conn, 503)
    end
  end

  defp unavailable(conn, status) do
    conn |> put_resp_header("cache-control", "private, no-store") |> send_resp(status, "")
  end
end
