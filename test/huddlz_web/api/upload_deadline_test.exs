defmodule HuddlzWeb.Api.UploadDeadlineTest do
  use HuddlzWeb.ApiCase, async: false

  alias Huddlz.Storage.ProfilePictures

  test "a decode that misses its deadline writes nothing and the next picture can be saved", %{
    conn: conn
  } do
    actor = generate(user())
    conn = authenticated_conn(conn, actor)
    test = self()

    Mox.stub(Huddlz.MockStorage, :put, fn _source, path, _type ->
      send(test, {:write, path})
      {:ok, path}
    end)

    Application.put_env(:huddlz, :picture_decode_timeout, 0)
    on_exit(fn -> Application.delete_env(:huddlz, :picture_decode_timeout) end)

    response = upload(conn)

    assert %{
             "errors" => [
               %{"detail" => "That picture took too long to process. Try a smaller picture."}
             ]
           } =
             json_response(response, 400)

    refute_received {:write, _}

    Application.delete_env(:huddlz, :picture_decode_timeout)

    assert {:ok, saved} =
             ProfilePictures.store(
               "test/fixtures/test_image.jpg",
               "photo.jpg",
               "image/jpeg",
               actor.id
             )

    assert_received {:write, path} when path == saved.thumbnail_path
  end

  defp upload(conn) do
    multipart_post(conn, "/api/json/profile_pictures/upload", %{"file" => "the_file"},
      type: "profile_picture",
      file: %{
        part_name: "the_file",
        path: "test/fixtures/test_image.jpg",
        filename: "photo.jpg",
        content_type: "image/jpeg"
      }
    )
  end
end
