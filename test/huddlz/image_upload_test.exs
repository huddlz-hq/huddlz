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

  @entry_points [
    {ProfilePictures, :store, ["owner"]},
    {GroupImages, :store, ["owner"]},
    {GroupImages, :store_pending, []},
    {HuddlCoverImages, :store, ["owner"]},
    {HuddlCoverImages, :store_pending, []},
    {HuddlPhotos, :store, ["owner"]}
  ]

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
  test "CMYK JPEGs without a profile are stored in sRGB", %{tmp_dir: tmp_dir} do
    keep_stored_files(tmp_dir)
    source = Path.join(tmp_dir, "print.jpg")

    for width <- [640, 3200] do
      red = Image.new!(width, 320, color: :red)
      {:ok, print} = Operation.colourspace(red, :VIPS_INTERPRETATION_CMYK)
      # Image keeps the CMYK profile when stripping metadata. This fixture needs an untagged JPEG.
      :ok = Operation.jpegsave(print, source, keep: [:VIPS_FOREIGN_KEEP_NONE])

      input = Image.open!(source)
      assert VipsImage.interpretation(input) == :VIPS_INTERPRETATION_CMYK
      assert {:ok, fields} = VipsImage.header_field_names(input)
      refute "icc-profile-data" in fields

      assert {:ok, saved} = ProfilePictures.store(source, "print.jpg", "image/jpeg", "owner")

      for path <- [saved.storage_path, saved.thumbnail_path] do
        image = Image.open!(Path.join(tmp_dir, Path.basename(path)))
        assert VipsImage.interpretation(image) == :VIPS_INTERPRETATION_sRGB
        [r, g, b] = Image.get_pixel!(image, 2, 2)
        assert r > g + 100 and r > b + 100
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

  test "a cover without a thumbnail is refused before copying any files" do
    Mox.deny(Huddlz.MockStorage, :copy, 3)

    cover = %{
      filename: "cover.jpg",
      content_type: "image/jpeg",
      size_bytes: 12,
      storage_path: "/uploads/huddl_cover_images/source/cover.jpg"
    }

    for source <- [
          cover,
          Map.put(cover, :thumbnail_path, nil),
          Map.put(cover, :thumbnail_path, "")
        ] do
      assert {:error, :missing_thumbnail} = HuddlCoverImages.duplicate(source, "copied-huddl")
    end
  end

  test "duplicating a cover copies its thumbnail path, not the image record" do
    test = self()

    Mox.stub(Huddlz.MockStorage, :copy, fn source, path, type ->
      send(test, {:copied, source, path, type})
      {:ok, path}
    end)

    cover = %{
      filename: "cover.jpg",
      content_type: "image/jpeg",
      size_bytes: 12,
      storage_path: "/uploads/huddl_cover_images/source/cover.jpg",
      thumbnail_path: "/uploads/huddl_cover_images/source/cover_thumb.jpg"
    }

    assert {:ok, copy} = HuddlCoverImages.duplicate(cover, "copied-huddl")
    thumbnail_path = HuddlCoverImages.generate_thumbnail_path(copy.storage_path)
    assert copy.thumbnail_path == thumbnail_path

    assert_received {:copied, "/uploads/huddl_cover_images/source/cover.jpg", storage_path,
                     "image/jpeg"}

    assert storage_path == copy.storage_path

    assert_received {:copied, "/uploads/huddl_cover_images/source/cover_thumb.jpg",
                     ^thumbnail_path, "image/jpeg"}
  end

  test "a missing thumbnail file fails the copy and cleans up the destination" do
    id = Ecto.UUID.generate()
    directory = "/uploads/huddl_cover_images/#{id}"
    source = directory <> "/source/cover.jpg"
    on_exit(fn -> File.rm_rf!(Path.join("priv/static", directory)) end)
    assert {:ok, ^source} = Storage.put("test/fixtures/test_image.jpg", source, "image/jpeg")

    cover = %{
      filename: "cover.jpg",
      content_type: "image/jpeg",
      size_bytes: 12,
      storage_path: source,
      thumbnail_path: HuddlCoverImages.generate_thumbnail_path(source)
    }

    assert {:error, :enoent} = HuddlCoverImages.duplicate(cover, "#{id}/copy")
    assert File.ls!(Path.join("priv/static", directory <> "/copy")) == []
    assert Storage.exists?(source)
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

  @tag :tmp_dir
  test "complete JPEG and PNG pictures keep only the image before any trailing data", %{
    tmp_dir: tmp_dir
  } do
    keep_stored_files(tmp_dir)
    whole = Image.open!("test/fixtures/test_image.jpg")
    appended = "appended video or depth map"

    for {extension, type} <- [{".jpg", "image/jpeg"}, {".png", "image/png"}],
        {storage, action, owner_args} <- @entry_points do
      filename = "appended" <> extension
      source = Path.join(tmp_dir, filename)
      File.write!(source, Image.write!(whole, :memory, suffix: extension) <> appended)

      assert {:ok, stored} = apply(storage, action, [source, filename, type] ++ owner_args)

      for path <- [stored.storage_path, stored.thumbnail_path] do
        kept = Path.join(tmp_dir, Path.basename(path))
        assert {:ok, _image} = Image.open(kept)
        refute File.read!(kept) =~ appended
      end
    end
  end

  @tag :tmp_dir
  test "a WebP whose declared length differs from its file size is refused unstored", %{
    tmp_dir: tmp_dir
  } do
    keep_stored_files(tmp_dir)

    <<"RIFF", length::little-32, body::binary>> =
      File.read!("test/fixtures/animated_transparent.webp")

    source = Path.join(tmp_dir, "length.webp")

    for {declared, trailing} <- [{length, "trailing"}, {length - 2, ""}, {length + 2, ""}],
        {storage, action, owner_args} <- @entry_points do
      File.write!(source, <<"RIFF", declared::little-32, body::binary, trailing::binary>>)

      assert {:error, :invalid_image} =
               apply(storage, action, [source, "length.webp", "image/webp"] ++ owner_args)
    end

    refute_received {:stored, _path, _type}
  end

  @tag :tmp_dir
  test "simultaneous uploads take turns reading, preparing and storing their pictures", %{
    tmp_dir: tmp_dir
  } do
    parent = self()
    source = "test/fixtures/test_image.jpg"
    second_source = Path.join(tmp_dir, "second.jpg")
    File.write!(second_source, "waiting for a picture")

    Mox.stub(Huddlz.MockStorage, :put, fn _file, path, _type ->
      if path == "/first.jpg" do
        send(parent, {:writing_first, self()})
        assert_receive :finish_first, 5_000
      end

      {:ok, path}
    end)

    first =
      Task.async(fn ->
        ImageUpload.store(source, "one.jpg", "image/jpeg", "/first.jpg", :square)
      end)

    assert_receive {:writing_first, writer}, 5_000

    second =
      Task.async(fn ->
        send(parent, :second_started)
        ImageUpload.store(second_source, "two.jpg", "image/jpeg", "/second.jpg", :square)
      end)

    assert_receive :second_started
    assert Task.yield(second, 200) == nil
    File.cp!(source, second_source)
    send(writer, :finish_first)
    assert {:ok, _} = Task.await(first)
    assert {:ok, _} = Task.await(second)
  end

  describe "decoding budgets" do
    # The fixtures are a few kilobytes each and would cost more to decode than
    # is allowed: 8000x6500 pixels, 301 frames, and four 4000x3300 frames. A
    # refusal names the megapixels that kind of picture may have.
    for {fixture, type, reason} <- [
          {"too_wide.png", "image/png", {:side_too_long, 16_383}},
          {"too_many_pixels.png", "image/png", {:too_many_pixels, 50}},
          {"too_many_frames.webp", "image/webp", :too_many_frames},
          {"too_many_frame_pixels.webp", "image/webp", {:too_many_pixels, 12}}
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
          assert {:error, unquote(Macro.escape(reason))} == apply(storage, action, args)
        end

        refute_received {:stored, _path, _type}
      end
    end

    # A decoder that must hold the whole picture is allowed fewer megapixels, by
    # what it holds for each pixel. Each kind is stored just under its limit and
    # refused just over it; a picture decoded a few rows at a time may have fifty.
    for {kind, megapixels, type, suffix, bands, options} <- [
          {"baseline JPEG", 50, "image/jpeg", ".jpg", 3, []},
          {"progressive JPEG", 33, "image/jpeg", ".jpg", 3, [interlace: true]},
          {"progressive JPEG without chroma subsampling", 16, "image/jpeg", ".jpg", 3,
           [interlace: true, "subsample-mode": :VIPS_FOREIGN_SUBSAMPLE_OFF]},
          {"PNG", 50, "image/png", ".png", 3, []},
          {"interlaced PNG", 33, "image/png", ".png", 3, [interlace: true]},
          {"interlaced PNG with transparency", 25, "image/png", ".png", 4, [interlace: true]},
          {"interlaced PNG with sixteen bits a channel", 12, "image/png", ".png", 4,
           [interlace: true, bitdepth: 16]},
          {"lossy WebP", 50, "image/webp", ".webp", 3, []},
          {"lossy WebP with transparency", 16, "image/webp", ".webp", 4, []},
          {"lossless WebP", 25, "image/webp", ".webp", 3, [lossless: true]},
          {"lossless WebP with transparency", 25, "image/webp", ".webp", 4, [lossless: true]}
        ] do
      @tag :tmp_dir
      test "a #{kind} may have #{megapixels} megapixels", %{tmp_dir: tmp_dir} do
        keep_stored_files(tmp_dir)
        megapixels = unquote(megapixels)
        side = megapixels |> Kernel.*(1_000_000) |> :math.sqrt() |> floor()

        for {width, expected} <- [{side - 40, :stored}, {side + 40, :refused}] do
          source = Path.join(tmp_dir, "#{expected}#{unquote(suffix)}")
          blank = blank(width, side, unquote(bands), unquote(options)[:bitdepth])
          options = Keyword.delete(unquote(options), :bitdepth)
          :ok = VipsImage.write_to_file(blank, source, options)
          assert File.stat!(source).size < 5_000_000

          result = HuddlPhotos.store(source, Path.basename(source), unquote(type), "owner")

          case expected do
            :stored -> assert {:ok, _stored} = result
            :refused -> assert result == {:error, {:too_many_pixels, megapixels}}
          end
        end
      end
    end

    defp blank(width, height, bands, 16) do
      {:ok, deep} =
        Operation.colourspace(blank(width, height, bands, nil), :VIPS_INTERPRETATION_RGB16)

      deep
    end

    defp blank(width, height, 3, _depth), do: Image.new!(width, height, color: [0, 0, 0])
    defp blank(width, height, 4, _depth), do: Image.new!(width, height, color: [0, 0, 0, 0])

    @tag :tmp_dir
    test "an animation may have 25 megapixels across its frames and 3 in each", %{
      tmp_dir: tmp_dir
    } do
      keep_stored_files(tmp_dir)

      for {width, height, frames, expected} <- [
            {1900, 1000, 13, :stored},
            {2000, 1000, 13, {:too_many_pixels, 25}},
            {1700, 1700, 8, :stored},
            {1800, 1800, 3, {:too_many_pixels, 9}}
          ] do
        source = Path.join(tmp_dir, "animation.webp")
        File.write!(source, animation(width, height, frames))
        result = HuddlPhotos.store(source, "animation.webp", "image/webp", "owner")

        case expected do
          :stored -> assert {:ok, _stored} = result
          refusal -> assert result == {:error, refusal}
        end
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

      assert {:error, {:too_many_pixels, 50}} =
               HuddlPhotos.store(wider, "wider.png", "image/png", "owner")

      longest = Path.join(tmp_dir, "longest.webp")
      File.write!(longest, animation(2, 2, 300))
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

    defp animation(width, height, frames) do
      # Neighbouring frames differ, or the encoder would merge them.
      shades =
        for frame <- 1..frames,
            do: Image.new!(width, height, color: [rem(frame * 37, 255), 0, 0])

      {:ok, strip} = Operation.arrayjoin(shades, across: 1)

      {:ok, paged} =
        VipsImage.mutate(strip, &MutableImage.set(&1, "page-height", :gint, height))

      {:ok, encoded} = VipsImage.write_to_buffer(paged, ".webp", lossless: true)
      encoded
    end
  end

  describe "the stored picture's dimensions" do
    # The gallery viewer is the one place a full-size picture is shown, at most
    # 65% of the screen's height, so nothing is kept larger than 2560 pixels a side.
    @tag :tmp_dir
    test "a larger picture is scaled down to 2560 pixels, upright and in its own colours", %{
      tmp_dir: tmp_dir
    } do
      keep_stored_files(tmp_dir)

      # The camera fixture fifty times larger: 4800x3200 as stored, 3200x4800 upright.
      camera = Image.resize!(Image.open!("test/fixtures/camera_orientation.jpg"), 50)

      for {storage, action, owner_args} <- @entry_points,
          {filename, type} <- [
            {"large.jpg", "image/jpeg"},
            {"large.png", "image/png"},
            {"large.webp", "image/webp"}
          ] do
        source = Path.join(tmp_dir, filename)
        Image.write!(camera, source)
        assert {:ok, stored} = apply(storage, action, [source, filename, type] ++ owner_args)

        original = Image.open!(Path.join(tmp_dir, Path.basename(stored.storage_path)))
        assert Image.shape(original) == {1707, 2560, 3}
        assert_upright_and_private(original)

        thumbnail = Image.open!(Path.join(tmp_dir, Path.basename(stored.thumbnail_path)))
        assert_upright_and_private(thumbnail)
      end
    end

    @tag :tmp_dir
    test "a larger picture keeps its transparency when it is scaled down", %{tmp_dir: tmp_dir} do
      keep_stored_files(tmp_dir)

      # Opaque red on the left half, fully transparent on the right.
      red = Image.new!(2000, 2000, color: [255, 0, 0, 255])
      clear = Image.new!(2000, 2000, color: [0, 0, 255, 0])
      {:ok, halves} = Operation.join(red, clear, :VIPS_DIRECTION_HORIZONTAL)

      for {filename, type} <- [{"clear.png", "image/png"}, {"clear.webp", "image/webp"}] do
        source = Path.join(tmp_dir, filename)
        Image.write!(halves, source)
        assert {:ok, stored} = HuddlPhotos.store(source, filename, type, "owner")

        original = Image.open!(Path.join(tmp_dir, Path.basename(stored.storage_path)))
        assert Image.shape(original) == {2560, 1280, 4}
        assert [red, green, blue, 255] = Image.get_pixel!(original, 640, 640)
        assert red > 245 and green < 10 and blue < 10
        assert [_, _, _, 0] = Image.get_pixel!(original, 1920, 640)
      end
    end

    @tag :tmp_dir
    test "a picture with sixteen bits a channel is stored with eight", %{tmp_dir: tmp_dir} do
      keep_stored_files(tmp_dir)

      {:ok, deep} =
        Operation.colourspace(Image.new!(64, 64, color: :red), :VIPS_INTERPRETATION_RGB16)

      source = Path.join(tmp_dir, "deep.png")
      Image.write!(deep, source)
      assert VipsImage.format(Image.open!(source)) == :VIPS_FORMAT_USHORT

      assert {:ok, stored} = HuddlPhotos.store(source, "deep.png", "image/png", "owner")
      original = Image.open!(Path.join(tmp_dir, Path.basename(stored.storage_path)))
      assert VipsImage.format(original) == :VIPS_FORMAT_UCHAR
      assert [255, 0, 0] = Image.get_pixel!(original, 32, 32)
    end
  end

  describe "the stored size limit" do
    # Noise as large as a stored picture may be. Saved at a middling quality, it
    # grows past the limit when it is written at a higher one.
    defp noisy_jpeg(path) do
      bands =
        for _band <- 1..3 do
          {:ok, noise} = Operation.gaussnoise(2560, 2560, sigma: 70.0, mean: 128.0)
          {:ok, bytes} = Operation.cast(noise, :VIPS_FORMAT_UCHAR)
          bytes
        end

      File.write!(
        path,
        Image.write!(Image.join_bands!(bands), :memory, suffix: ".jpg", quality: 60)
      )
    end

    @tag :tmp_dir
    test "a picture that would outgrow the limit is written at a lower quality to fit", %{
      tmp_dir: tmp_dir
    } do
      keep_stored_files(tmp_dir)
      source = Path.join(tmp_dir, "grows.jpg")
      noisy_jpeg(source)
      assert File.stat!(source).size < 5_000_000

      {:ok, at_full_quality, _thumbnail} =
        ImageProcessing.prepare(File.read!(source), "image/jpeg", :square)

      assert byte_size(at_full_quality) > 5_242_880

      for {storage, action, owner_args} <- @entry_points do
        args = [source, "grows.jpg", "image/jpeg"] ++ owner_args
        assert {:ok, stored} = apply(storage, action, args)
        assert stored.size_bytes <= storage.max_file_size()
        kept = Path.join(tmp_dir, Path.basename(stored.storage_path))
        assert File.stat!(kept).size == stored.size_bytes
        assert Image.shape(Image.open!(kept)) == {2560, 2560, 3}
      end
    end

    # PNG is lossless, so there is no lower quality to write it at.
    @tag :tmp_dir
    test "a picture that cannot be written within the limit is refused unstored", %{
      tmp_dir: tmp_dir
    } do
      keep_stored_files(tmp_dir)
      source = Path.join(tmp_dir, "outgrows.png")
      noisy_jpeg(source)
      assert File.stat!(source).size < 5_000_000

      for {storage, action, owner_args} <- @entry_points do
        args = [source, "outgrows.png", "image/png"] ++ owner_args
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
               :square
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
