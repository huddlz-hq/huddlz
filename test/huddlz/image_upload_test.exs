defmodule Huddlz.ImageUploadTest do
  use ExUnit.Case, async: true

  setup do
    Mox.stub_with(Huddlz.MockStorage, Huddlz.Storage.Local)
    :ok
  end

  alias Huddlz.ImageProcessing
  alias Huddlz.Storage
  alias Huddlz.Storage.{GroupImages, HuddlCoverImages, HuddlPhotos, ImageUpload, ProfilePictures}
  alias Vix.Vips.Image, as: VipsImage

  for {storage, action} <- [
        {ProfilePictures, :store},
        {GroupImages, :store},
        {GroupImages, :store_pending},
        {HuddlCoverImages, :store},
        {HuddlCoverImages, :store_pending},
        {HuddlPhotos, :store}
      ] do
    owner_args = if action == :store, do: ["owner"], else: []

    @tag :tmp_dir
    test "#{inspect(storage)}.#{action} stores upright pictures without camera metadata", %{
      tmp_dir: tmp_dir
    } do
      Mox.stub(Huddlz.MockStorage, :put, fn source, path, _type ->
        File.cp!(source, Path.join(tmp_dir, Path.basename(path)))
        {:ok, path}
      end)

      # Display P3 pixels, red on the left and blue on the right, with orientation 6.
      camera = Image.open!("test/fixtures/camera_orientation.jpg")

      for {filename, type} <- [
            {"camera.jpg", "image/jpeg"},
            {"camera.png", "image/png"},
            {"camera.webp", "image/webp"}
          ] do
        source = Path.join(tmp_dir, filename)
        Image.write!(camera, source)
        args = [source, filename, type] ++ unquote(owner_args)
        assert {:ok, stored} = apply(unquote(storage), unquote(action), args)

        original = Image.open!(Path.join(tmp_dir, Path.basename(stored.storage_path)))
        assert Image.shape(original) == {64, 96, 3}
        assert_upright_and_private(original)

        thumbnail = Image.open!(Path.join(tmp_dir, Path.basename(stored.thumbnail_path)))
        assert_upright_and_private(thumbnail)
      end
    end
  end

  defp assert_upright_and_private(image) do
    assert {:ok, fields} = VipsImage.header_field_names(image)
    assert Enum.filter(fields, &String.starts_with?(&1, ~w(exif orientation xmp iptc icc))) == []

    {width, height, _} = Image.shape(image)
    [red, green, blue] = Image.get_pixel!(image, div(width, 2), div(height, 4))
    assert red > 245 and green < 10 and blue < 10
    [red, green, blue] = Image.get_pixel!(image, div(width, 2), div(3 * height, 4))
    assert blue > 245 and green < 10 and red < 10
  end

  test "a failed thumbnail write removes the newly stored original" do
    directory = "/uploads/image-upload-test/#{Ecto.UUID.generate()}"
    destination = directory <> "/photo.jpg"
    # A directory where the thumbnail should be makes the real adapter fail.
    File.mkdir_p!(Path.join("priv/static", ImageUpload.thumbnail_path(destination)))
    on_exit(fn -> File.rm_rf!(Path.join("priv/static", directory)) end)

    assert {:error, _} =
             ImageUpload.store(
               "test/fixtures/test_image.jpg",
               "photo.jpg",
               "image/jpeg",
               destination,
               &ImageProcessing.create_thumbnail/1
             )

    refute Storage.exists?(destination)
  end

  test "cover and gallery uploads agree on the advertised five megabyte limit" do
    for storage <- [HuddlCoverImages, HuddlPhotos] do
      assert :ok = storage.validate_file_size(5_000_000)
      assert {:error, _} = storage.validate_file_size(5_000_001)
    end
  end
end
