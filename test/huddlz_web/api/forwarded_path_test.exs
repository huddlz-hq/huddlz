defmodule HuddlzWeb.ForwardedPathTest do
  use HuddlzWeb.ApiCase, async: true

  import ExUnit.CaptureLog

  test "encoded path segments receive the same missing-route response", %{conn: conn} do
    paths = [
      "/api/%6Ason/groups",
      "/api/json/%67roups",
      "/api/json/groups/%2F",
      "/api/json/groups/%2E%2E",
      "/api/json/groups/%C0%AF",
      "/api/json/groups/%",
      "/gql/%70layground",
      "/mcp/%"
    ]

    for path <- paths do
      {response, log} = with_log([level: :error], fn -> get(conn, path) end)

      assert log == ""
      assert response_content_type(response, :json) =~ "application/vnd.api+json"

      assert %{"errors" => [%{"code" => "no_route_found", "status" => "404"}]} =
               json_response(response, 404)
    end
  end

  test "an encoded query value is accepted on a plain resource path", %{conn: conn} do
    response = get(conn, "/api/json/groups?fields%5Bgroup%5D=%6Eame")
    assert %{"data" => groups} = json_response(response, 200)
    assert is_list(groups)
  end
end
