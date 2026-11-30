defmodule HuddlzWeb.Api.UploadRefusalTest do
  @moduledoc """
  A picture the upload path refuses comes back as an ordinary API error, with
  the same wording whichever transport carried it.
  """
  use HuddlzWeb.ApiCase, async: true

  # A complete one-pixel GIF: a real picture in a format the app does not accept.
  @gif Base.decode64!("R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7")

  @tag :tmp_dir
  test "a picture in a format the app does not accept", %{conn: conn, tmp_dir: tmp_dir} do
    path = Path.join(tmp_dir, "picture.jpg")
    File.write!(path, @gif)

    assert refusals(conn, path, "picture.jpg", "image/jpeg") ==
             {"That file could not be read as an image.",
              "That file could not be read as an image."}
  end

  test "a picture that was cut short", %{conn: conn} do
    assert refusals(conn, "test/fixtures/cut_short.jpg", "cut_short.jpg", "image/jpeg") ==
             {"That file could not be read as an image.",
              "That file could not be read as an image."}
  end

  # The message JSON:API and GraphQL each give for the same refused profile picture.
  defp refusals(conn, path, filename, content_type) do
    conn = authenticated_conn(conn, generate(user()))

    json =
      multipart_post(conn, "/api/json/profile_pictures/upload", %{"file" => "the_file"},
        type: "profile_picture",
        file: %{part_name: "the_file", path: path, filename: filename, content_type: content_type}
      )

    assert %{"errors" => [%{"detail" => json_message}]} = json_response(json, 400)

    graphql =
      post(conn, "/gql", %{
        "query" => """
        mutation {
          uploadProfilePicture(input: {file: "the_file"}) {
            result { id }
            errors { message }
          }
        }
        """,
        "the_file" => %Plug.Upload{path: path, filename: filename, content_type: content_type}
      })

    assert %{
             "data" => %{
               "uploadProfilePicture" => %{
                 "result" => nil,
                 "errors" => [%{"message" => graphql_message}]
               }
             }
           } = json_response(graphql, 200)

    {json_message, graphql_message}
  end
end
