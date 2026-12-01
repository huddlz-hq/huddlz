defmodule HuddlzWeb.Api.UploadDeadlineTest do
  use HuddlzWeb.ApiCase, async: false

  alias Huddlz.Storage.{ImageUpload, ProfilePictures}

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

  test "the next profile picture is saved when the idle decoder exits", %{conn: conn} do
    actor = generate(user())
    Mox.stub(Huddlz.MockStorage, :put, fn _source, path, _type -> {:ok, path} end)

    peer = decoder_peer()
    :ok = :peer.stop(peer)

    assert %{"data" => %{"type" => "profile_picture"}} =
             conn |> authenticated_conn(actor) |> upload() |> json_response(201)
  end

  test "a replacement is ready to process pictures before its first upload" do
    peer = decoder_peer()
    :ok = :peer.stop(peer)
    replacement = decoder_peer()
    assert replacement != peer
    assert {:file, _} = :peer.call(replacement, :code, :is_loaded, [Vix.Vips.Operation])
  end

  defp decoder_peer do
    NimblePool.checkout!(ImageUpload, :upload, fn _from, decoder -> {decoder.peer, decoder} end)
  end

  test "an upload waiting behind another picture receives a retry message", %{conn: conn} do
    actor = generate(user())
    conn = authenticated_conn(conn, actor)
    parent = self()

    Mox.stub(Huddlz.MockStorage, :put, fn _source, path, _type ->
      if path == "/occupied.jpg" do
        send(parent, :occupied)

        receive do
          :release -> :ok
        after
          2_000 -> :ok
        end
      end

      {:ok, path}
    end)

    first =
      Task.async(fn ->
        ImageUpload.store(
          "test/fixtures/test_image.jpg",
          "first.jpg",
          "image/jpeg",
          "/occupied.jpg",
          :square
        )
      end)

    assert_receive :occupied, 5_000
    Application.put_env(:huddlz, :picture_checkout_timeout, 20)
    on_exit(fn -> Application.delete_env(:huddlz, :picture_checkout_timeout) end)

    response = upload(conn)
    send(first.pid, :release)
    assert {:ok, _} = Task.await(first)

    assert %{"errors" => [%{"detail" => "Picture uploads are busy. Please try again."}]} =
             json_response(response, 400)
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
