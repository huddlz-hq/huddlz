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
  alias Vix.Vips.MutableImage
  alias Vix.Vips.Operation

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

  @tag :tmp_dir
  test "every way of writing an accepted format is refused when its last bytes are missing", %{
    tmp_dir: tmp_dir
  } do
    keep_stored_files(tmp_dir)
    whole = Image.open!("test/fixtures/test_image.jpg")

    {:ok, lossless} = VipsImage.write_to_buffer(whole, ".webp", lossless: true)

    variants = [
      {"progressive.jpg", "image/jpeg",
       Image.write!(whole, :memory, suffix: ".jpg", progressive: true)},
      {"interlaced.png", "image/png",
       Image.write!(whole, :memory, suffix: ".png", progressive: true)},
      {"lossless.webp", "image/webp", lossless},
      {"animated.webp", "image/webp", File.read!("test/fixtures/animated_transparent.webp")}
    ]

    for {filename, type, complete} <- variants, missing <- [12, 8, 4, 2, 1] do
      source = Path.join(tmp_dir, filename)
      File.write!(source, binary_part(complete, 0, byte_size(complete) - missing))

      assert {:error, :invalid_image} = HuddlPhotos.store(source, filename, type, "owner"),
             "#{filename} without its last #{missing} bytes was accepted"
    end

    refute_received {:stored, _path, _type}
  end

  # Phones append a video or a depth map after a complete JPEG, so bytes after the
  # end of a complete picture are not damage. They are never read and never stored.
  @tag :tmp_dir
  test "bytes after the end of a complete picture are ignored and not stored", %{
    tmp_dir: tmp_dir
  } do
    keep_stored_files(tmp_dir)
    whole = Image.open!("test/fixtures/test_image.jpg")
    appended = String.duplicate("appended video ", 64)

    for {extension, type} <- [
          {".jpg", "image/jpeg"},
          {".png", "image/png"},
          {".webp", "image/webp"}
        ] do
      source = Path.join(tmp_dir, "appended" <> extension)
      File.write!(source, Image.write!(whole, :memory, suffix: extension) <> appended)

      assert {:ok, stored} = HuddlPhotos.store(source, "appended" <> extension, type, "owner")
      kept = Path.join(tmp_dir, Path.basename(stored.storage_path))
      assert Image.shape(Image.open!(kept)) == {400, 400, 3}
      refute File.read!(kept) =~ "appended video"
    end
  end

  @entry_points [
    {ProfilePictures, :store, ["owner"]},
    {GroupImages, :store, ["owner"]},
    {GroupImages, :store_pending, []},
    {HuddlCoverImages, :store, ["owner"]},
    {HuddlCoverImages, :store_pending, []},
    {HuddlPhotos, :store, ["owner"]}
  ]

  describe "decoding budgets" do
    # The fixtures are a few kilobytes each and decode to more than the budget:
    # 8000x6500 pixels, 301 frames, and four 4000x3300 frames.
    for {fixture, type, reason} <- [
          {"too_many_pixels.png", "image/png", :too_many_pixels},
          {"too_many_frames.webp", "image/webp", :too_many_frames},
          {"too_many_frame_pixels.webp", "image/webp", :too_many_pixels}
        ] do
      @tag :tmp_dir
      test "#{fixture} is refused at every entry point before anything is stored", %{
        tmp_dir: tmp_dir
      } do
        keep_stored_files(tmp_dir)
        source = Path.join("test/fixtures", unquote(fixture))
        assert File.stat!(source).size < 20_000

        for {storage, action, owner_args} <- @entry_points do
          args = [source, unquote(fixture), unquote(type)] ++ owner_args
          assert {:error, unquote(reason)} = apply(storage, action, args)
        end

        refute_received {:stored, _path, _type}
      end
    end

    @tag :tmp_dir
    test "a picture or animation exactly on a budget is stored", %{tmp_dir: tmp_dir} do
      keep_stored_files(tmp_dir)

      # 7071 squared is the largest square under fifty million pixels.
      square = Path.join(tmp_dir, "square.png")
      Image.write!(Image.new!(7071, 7071, bands: 1), square)
      assert {:ok, _stored} = HuddlPhotos.store(square, "square.png", "image/png", "owner")

      wider = Path.join(tmp_dir, "wider.png")
      Image.write!(Image.new!(7072, 7071, bands: 1), wider)

      assert {:error, :too_many_pixels} =
               HuddlPhotos.store(wider, "wider.png", "image/png", "owner")

      longest = Path.join(tmp_dir, "longest.webp")
      File.write!(longest, animation(300))
      assert {:ok, stored} = HuddlPhotos.store(longest, "longest.webp", "image/webp", "owner")
      kept = Image.open!(Path.join(tmp_dir, Path.basename(stored.storage_path)), pages: :all)
      assert Image.pages(kept) == 300
    end

    @tag :tmp_dir
    test "an animation over the frame budget is stored as a still when declared as one", %{
      tmp_dir: tmp_dir
    } do
      keep_stored_files(tmp_dir)

      assert {:ok, stored} =
               HuddlPhotos.store(
                 "test/fixtures/too_many_frames.webp",
                 "still.webp",
                 "image/png",
                 "owner"
               )

      assert stored_loader(tmp_dir, stored.storage_path) == "pngload"
    end

    defp animation(frames) do
      # Neighbouring frames differ, or the encoder would merge them.
      shades = for frame <- 1..frames, do: Image.new!(2, 2, color: [rem(frame * 37, 255), 0, 0])
      {:ok, strip} = Operation.arrayjoin(shades, across: 1)

      {:ok, paged} =
        VipsImage.mutate(strip, &MutableImage.set(&1, "page-height", :gint, 2))

      Image.write!(paged, :memory, suffix: ".webp")
    end
  end

  describe "the stored size limit" do
    # Noise saved at a low quality grows when it is written at a higher one.
    defp noisy_jpeg(path, width, height) do
      {:ok, noise} = Operation.gaussnoise(width, height, sigma: 60.0, mean: 128.0)
      {:ok, bytes} = Operation.cast(noise, :VIPS_FORMAT_UCHAR)
      Image.write!(Image.join_bands!([bytes, bytes, bytes]), path, quality: 30)
    end

    @tag :tmp_dir
    test "a picture that would outgrow the limit is written at a lower quality to fit", %{
      tmp_dir: tmp_dir
    } do
      keep_stored_files(tmp_dir)
      source = Path.join(tmp_dir, "grows.jpg")
      noisy_jpeg(source, 3600, 2400)
      assert File.stat!(source).size < 5_000_000

      {:ok, at_full_quality} =
        ImageProcessing.create_original(File.read!(source), "image/jpeg")

      assert byte_size(at_full_quality) > 5_242_880

      for {storage, action, owner_args} <- @entry_points do
        args = [source, "grows.jpg", "image/jpeg"] ++ owner_args
        assert {:ok, stored} = apply(storage, action, args)
        assert stored.size_bytes <= storage.max_file_size()
        kept = Path.join(tmp_dir, Path.basename(stored.storage_path))
        assert File.stat!(kept).size == stored.size_bytes
        assert Image.shape(Image.open!(kept)) == {3600, 2400, 3}
      end
    end

    @tag :tmp_dir
    test "a picture that cannot be written within the limit is refused unstored", %{
      tmp_dir: tmp_dir
    } do
      keep_stored_files(tmp_dir)
      source = Path.join(tmp_dir, "outgrows.jpg")
      noisy_jpeg(source, 4800, 3200)
      assert File.stat!(source).size < 5_000_000

      for {storage, action, owner_args} <- @entry_points do
        args = [source, "outgrows.jpg", "image/jpeg"] ++ owner_args
        assert {:error, reason} = apply(storage, action, args)
        assert reason in [:too_large, "File too large. Maximum size: 5MB"]
      end

      refute_received {:stored, _path, _type}
    end
  end

  # Copies libvips still opens, because the header is whole, but cannot fully decode.
  defp incomplete_copies(complete, extension) do
    size = byte_size(complete)
    half = div(size, 2)
    <<head::binary-size(^half), _::binary-size(64), tail::binary>> = complete

    # The shortest cuts leave every pixel in place and remove only the end of the file:
    # the JPEG end-of-image marker, the PNG IEND chunk, the end of the WebP RIFF data.
    cut =
      [{"its second half missing", binary_part(complete, 0, half)}] ++
        for missing <- [16, 12, 8, 4, 2, 1] do
          {"its last #{missing} bytes missing", binary_part(complete, 0, size - missing)}
        end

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
