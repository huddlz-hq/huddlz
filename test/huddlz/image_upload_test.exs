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
    test "#{inspect(storage)}.#{action} stores the declared type under its own extension", %{
      tmp_dir: tmp_dir
    } do
      keep_stored_files(tmp_dir)
      camera = Image.open!("test/fixtures/camera_orientation.jpg")

      for source_extension <- ~w(.jpg .png .webp),
          filename_extension <- ~w(.jpg .jpeg .png .webp),
          {type, extension, loader} <- [
            {"image/jpeg", ".jpg", "jpegload"},
            {"image/png", ".png", "pngload"},
            {"image/webp", ".webp", "webpload"}
          ] do
        source = Path.join(tmp_dir, "source" <> source_extension)
        Image.write!(camera, source)
        args = [source, "picture" <> filename_extension, type] ++ unquote(owner_args)
        assert {:ok, stored} = apply(unquote(storage), unquote(action), args)

        assert Path.extname(stored.storage_path) == extension
        assert_received {:stored, path, ^type} when path == stored.storage_path
        assert stored_loader(tmp_dir, stored.storage_path) == loader

        assert_received {:stored, path, "image/jpeg"} when path == stored.thumbnail_path
        assert stored_loader(tmp_dir, stored.thumbnail_path) == "jpegload"
      end
    end
  end

  @tag :tmp_dir
  test "an animated WebP declared as a JPEG is stored as a one-frame JPEG", %{tmp_dir: tmp_dir} do
    keep_stored_files(tmp_dir)

    assert {:ok, stored} =
             HuddlPhotos.store(
               "test/fixtures/animated_transparent.webp",
               "animated.webp",
               "image/jpeg",
               "owner"
             )

    assert Path.extname(stored.storage_path) == ".jpg"
    assert stored_loader(tmp_dir, stored.storage_path) == "jpegload"
    original = Image.open!(Path.join(tmp_dir, Path.basename(stored.storage_path)))
    assert {Image.width(original), Image.height(original)} == {16, 8}
  end

  @tag :tmp_dir
  test "a copied cover keeps the stored extension, not the uploaded filename's", %{
    tmp_dir: tmp_dir
  } do
    keep_stored_files(tmp_dir)
    Mox.stub(Huddlz.MockStorage, :copy, fn _source, path, _type -> {:ok, path} end)

    assert {:ok, stored} =
             HuddlCoverImages.store(
               "test/fixtures/test_image.jpg",
               "cover.png",
               "image/jpeg",
               "source-huddl"
             )

    cover = Map.merge(stored, %{filename: "cover.png", content_type: "image/jpeg"})
    assert {:ok, copy} = HuddlCoverImages.duplicate(cover, "copied-huddl")
    assert Path.extname(copy.storage_path) == ".jpg"
  end

  @tag :tmp_dir
  test "pictures libvips can read but the app does not accept are refused unstored", %{
    tmp_dir: tmp_dir
  } do
    keep_stored_files(tmp_dir)
    camera = Image.open!("test/fixtures/camera_orientation.jpg")
    svg = Path.join(tmp_dir, "vector.svg")

    File.write!(svg, """
    <svg xmlns="http://www.w3.org/2000/svg" width="96" height="64">
      <rect width="96" height="64" fill="red"/>
    </svg>
    """)

    # Formats this libvips build cannot write or read are left out instead of failing.
    written =
      for suffix <- ~w(.gif .tif .avif .heic .bmp),
          path = Path.join(tmp_dir, "other" <> suffix),
          match?({:ok, _}, Image.write(camera, path)),
          do: path

    readable = Enum.filter([svg | written], &match?({:ok, _}, Image.open(&1)))

    for source <- readable,
        {filename, type} <- [
          {"picture.jpg", "image/jpeg"},
          {"picture.png", "image/png"},
          {"picture.webp", "image/webp"}
        ] do
      assert {:error, :invalid_image} = HuddlPhotos.store(source, filename, type, "owner"),
             "#{Path.extname(source)} bytes were accepted as #{type}"
    end

    refute_received {:stored, _path, _type}
  end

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
    test "#{inspect(storage)}.#{action} refuses a picture that is cut short or damaged", %{
      tmp_dir: tmp_dir
    } do
      keep_stored_files(tmp_dir)
      whole = Image.open!("test/fixtures/test_image.jpg")

      for {extension, type} <- [
            {".jpg", "image/jpeg"},
            {".png", "image/png"},
            {".webp", "image/webp"}
          ],
          complete = Image.write!(whole, :memory, suffix: extension),
          {damage, incomplete} <- incomplete_copies(complete, extension) do
        source = Path.join(tmp_dir, "incomplete" <> extension)
        File.write!(source, incomplete)
        args = [source, "incomplete" <> extension, type] ++ unquote(owner_args)

        assert {:error, :invalid_image} = apply(unquote(storage), unquote(action), args),
               "a #{extension} with #{damage} was accepted"
      end

      refute_received {:stored, _path, _type}
    end
  end

  # Copies libvips still opens, because the header is whole, but cannot fully decode.
  defp incomplete_copies(complete, extension) do
    size = byte_size(complete)
    half = div(size, 2)
    <<head::binary-size(^half), _::binary-size(64), tail::binary>> = complete

    cut = [
      {"its second half missing", binary_part(complete, 0, half)},
      {"its last 16 bytes missing", binary_part(complete, 0, size - 16)}
    ]

    # Only PNG checksums its pixel data, so only there is every overwrite detectable.
    if extension == ".png",
      do: [{"64 bytes overwritten", head <> :binary.copy(<<0>>, 64) <> tail} | cut],
      else: cut
  end

  defp keep_stored_files(tmp_dir) do
    test = self()

    Mox.stub(Huddlz.MockStorage, :put, fn source, path, type ->
      File.cp!(source, Path.join(tmp_dir, Path.basename(path)))
      send(test, {:stored, path, type})
      {:ok, path}
    end)
  end

  defp stored_loader(tmp_dir, path) do
    image = Image.open!(Path.join(tmp_dir, Path.basename(path)))
    {:ok, loader} = VipsImage.header_value(image, "vips-loader")
    loader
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
