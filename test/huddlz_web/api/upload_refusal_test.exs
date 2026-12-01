defmodule HuddlzWeb.Api.UploadRefusalTest do
  @moduledoc """
  A picture the upload path refuses comes back as an ordinary API error, with
  the same wording whichever transport carried it.
  """
  use HuddlzWeb.ApiCase, async: true

  alias Vix.Vips.Image, as: VipsImage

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

  test "a picture with more pixels than the budget", %{conn: conn} do
    message = "That picture is too big. Choose one with 50 megapixels or fewer in total."

    assert refusals(conn, "test/fixtures/too_many_pixels.png", "big.png", "image/png") ==
             {message, message}
  end

  # A progressive JPEG without chroma subsampling makes its decoder hold six
  # bytes for each pixel, so it is allowed fewer megapixels than a baseline one.
  @tag :tmp_dir
  test "a picture whose kind costs more to decode names its own limit", %{
    conn: conn,
    tmp_dir: tmp_dir
  } do
    path = Path.join(tmp_dir, "progressive.jpg")

    :ok =
      VipsImage.write_to_file(Image.new!(4100, 4000, color: [0, 0, 0]), path,
        interlace: true,
        "subsample-mode": :VIPS_FOREIGN_SUBSAMPLE_OFF
      )

    message = "That picture is too big. Choose one with 16 megapixels or fewer in total."
    assert refusals(conn, path, "progressive.jpg", "image/jpeg") == {message, message}
  end

  test "an animation with more frames than the budget", %{conn: conn} do
    message = "That animation is too long. Choose one with 300 frames or fewer."

    assert refusals(conn, "test/fixtures/too_many_frames.webp", "long.webp", "image/webp") ==
             {message, message}
  end

  @tag :tmp_dir
  test "a huddl cover over the size limit", %{tmp_dir: tmp_dir} do
    owner = generate(user())
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    huddl = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))

    path = Path.join(tmp_dir, "huge.jpg")
    File.write!(path, :binary.copy(<<0>>, 5_000_001))
    upload = %Plug.Upload{path: path, filename: "huge.jpg", content_type: "image/jpeg"}

    assert {:error, %Ash.Error.Invalid{errors: [error]}} =
             Huddlz.Communities.HuddlCoverImage
             |> Ash.Changeset.for_create(:upload, %{file: upload, huddl_id: huddl.id},
               actor: owner
             )
             |> Ash.create()

    assert Exception.message(error) =~ "File too large. Maximum size: 5MB"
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
