defmodule Huddlz.ImageProcessing do
  @moduledoc """
  Turns an uploaded picture into the full-size picture and thumbnail that are
  stored upright at eight bits a channel, with camera metadata removed. Pictures
  in CMYK or with an embedded colour profile are converted to sRGB.

  A picture is read only when its leading bytes mark it as a JPEG, PNG or WebP,
  and only by that format's own loader, so no other loader libvips ships is
  reachable from an upload.

  ## What is kept

  Full-size still pictures fit within 2560x2560 pixels for the gallery viewer.
  An animation kept as WebP retains its canvas, frame timing and loop count.
  Its pixel and frame limits also bound the work of encoding it.

  ## What is refused

  A few kilobytes can describe billions of pixels, so every picture is measured
  from its header, which libvips reads without decoding, and refused before any
  pixel is decoded when decoding it would hold too much in memory.

  Each side is limited to 16,383 pixels, the maximum dimension of a WebP still.
  This bounds the length of a scanline as well as the total number of pixels.
  A baseline JPEG and a PNG that is not interlaced are decoded a few rows at a
  time and scaled as they go, so they are held to 50 megapixels. Other formats
  hold the whole picture before the first row comes out: a progressive
  JPEG its coefficients, an interlaced PNG its pixels, a WebP its canvas. Those
  have pixel limits based on a 96 MiB decoder allowance, estimated
  from the bytes each kind holds for each pixel: 33 megapixels for a progressive
  JPEG with 4:2:0 colour, 16 for full-chroma RGB and 12 for CMYK, 33 for an
  interlaced PNG, 25 with
  transparency and 12 at sixteen bits a channel, 25 for a lossless WebP and 16
  for a lossy one with transparency. A lossy WebP without transparency holds
  little enough to have all 50. An animation kept as WebP is held to 25
  megapixels across its frames, 3 in each, and 300 frames.

  The limits were checked with a running release under a 1 GiB Linux cgroup
  limit. `Huddlz.Storage.ImageUpload` admits one upload at a time per node.
  `configure_libvips/0` sets one libvips worker and disables the operation cache.
  """

  alias Huddlz.ImageProcessing.JPEG
  alias Vix.Vips.Image, as: VipsImage
  alias Vix.Vips.Operation

  @stored_side 2560
  @thumbnails %{square: {256, 256}, banner: {1280, 720}}

  @max_side 16_383
  @max_pixels 50_000_000
  @max_frames 300
  @decoder_budget 96 * 1024 * 1024
  @animation_frame_bytes 32

  # The full-size picture is written at the first of these that fits.
  @original_qualities [92, 84, 76]

  @suffixes %{"image/jpeg" => ".jpg", "image/png" => ".png", "image/webp" => ".webp"}

  # A picture that is cut short or that its decoder reports as damaged fails to
  # decode instead of coming back with the missing rows filled in. Decoder
  # warnings do not fail it: cameras write JPEGs that decode whole with warnings.
  @fail_on :VIPS_FAIL_ON_ERROR

  @doc """
  Holds libvips to what the budgets were measured with: one worker, and no cache
  of finished operations, which would keep decoded pictures alive after an upload.
  """
  def configure_libvips do
    Vix.Vips.concurrency_set(1)
    Vix.Vips.cache_set_max(0)
  end

  @doc "The most frames an animation may have when all of them are kept."
  def max_frames, do: @max_frames

  @doc "The extension a picture written as `type` is stored under."
  def extension(type), do: Map.fetch(@suffixes, type)

  @doc """
  Returns `{:ok, original, thumbnail}`: the full-size picture encoded as `type`,
  whatever format the source is in, and a JPEG thumbnail cropped to `shape`
  (`:square` or `:banner`).

  A picture saved at a low quality grows when it is written at a higher one, so
  `fits?` is asked about each encoding's size in bytes and the quality is lowered
  until it agrees. PNG is lossless and is written once. When nothing fits, the
  smallest encoding is returned for the caller to refuse.

  Returns `{:error, {:too_many_pixels, megapixels}}`, naming the most this kind
  of picture may have, or `{:error, :too_many_frames}`, for a picture that would
  cost too much to decode.
  """
  def prepare(binary, type, shape, fits? \\ fn _bytes -> true end) do
    with {:ok, suffix} <- extension(type),
         {:ok, upright} <- upright(binary, type),
         {:ok, original} <- encode_to_fit(upright, suffix, fits?),
         {:ok, first_frame} <- first_frame(upright),
         {:ok, thumbnail} <- thumbnail(first_frame, @thumbnails[shape]),
         {:ok, thumbnail} <- encode(thumbnail, ".jpg", 85) do
      {:ok, original, thumbnail}
    else
      :error -> {:error, :unsupported_type}
      {:error, _} = error -> error
    end
  end

  # Crop before enlarging: a panorama needs only its centre for the thumbnail.
  # Rounding up retains the edge pixels needed for the final aspect-ratio crop.
  defp thumbnail(image, {width, height}) do
    source_width = VipsImage.width(image)
    source_height = VipsImage.height(image)
    crop_width = min(source_width, ceil(source_height * width / height))
    crop_height = min(source_height, ceil(source_width * height / width))

    with {:ok, centre} <- Image.crop(image, :center, :middle, crop_width, crop_height) do
      Image.thumbnail(centre, width, height: height, crop: :center)
    end
  end

  defp encode_to_fit(image, ".png", _fits?), do: encode(image, ".png", 92)

  defp encode_to_fit(image, suffix, fits?) do
    Enum.reduce_while(@original_qualities, nil, fn quality, _larger ->
      image |> encode(suffix, quality) |> keep_if_fitting(fits?)
    end)
  end

  defp keep_if_fitting({:ok, encoded} = smallest, fits?),
    do: if(fits?.(byte_size(encoded)), do: {:halt, smallest}, else: {:cont, smallest})

  defp keep_if_fitting({:error, _} = error, _fits?), do: {:halt, error}

  defp encode(image, suffix, quality) do
    Image.write(image, :memory, suffix: suffix, quality: quality, strip_metadata: true)
  end

  # Resolve the profile on the decoded source, before resizing or cropping.
  # Only libvips needs its contents.
  defp normalize_color(image) do
    with {:ok, fields} <- VipsImage.header_field_names(image) do
      cond do
        "icc-profile-data" in fields ->
          Operation.icc_transform(image, "srgb", embedded: true)

        VipsImage.interpretation(image) == :VIPS_INTERPRETATION_CMYK ->
          Operation.icc_transform(image, "srgb", "input-profile": "cmyk")

        true ->
          {:ok, image}
      end
    end
  end

  defp first_frame(image) do
    case VipsImage.header_value(image, "page-height") do
      {:ok, height} -> Operation.extract_area(image, 0, 0, VipsImage.width(image), height)
      {:error, _} -> {:ok, image}
    end
  end

  # The picture in memory, turned upright. An animation keeps its frames only
  # when both the source and the format written can hold them.
  defp upright(binary, type) do
    with {:ok, source} <- source(binary) do
      if source.frames > 1 and type == "image/webp",
        do: upright_animation(source),
        else: upright_still(source)
    end
  end

  # Decoded a few rows at a time where the format allows it, at a fraction of
  # its size where the decoder can scale, and held in memory only once it is no
  # larger than what is stored. Turning it needs every row at once, so that
  # comes last.
  defp upright_still(source) do
    with :ok <- within_budget(source, 1),
         {:ok, image} <- decode(source, [access: :VIPS_ACCESS_SEQUENTIAL] ++ source.shrink),
         {:ok, image} <- eight_bits(image),
         {:ok, image} <- fit_stored_side(image),
         {:ok, image} <- VipsImage.copy_memory(image) do
      autorotate(image)
    end
  end

  # Frames are turned one at a time, and almost no animation asks to be turned.
  defp upright_animation(source) do
    with :ok <- within_budget(source, source.frames),
         {:ok, image} <- decode(source, n: -1) do
      if flag(image, "orientation") in [0, 1],
        do: {:ok, image},
        else: Image.map_join_pages(image, &autorotate/1)
    end
  end

  defp autorotate(image) do
    with {:ok, {upright, _flags}} <- Image.autorotate(image), do: {:ok, upright}
  end

  defp eight_bits(image) do
    case VipsImage.interpretation(image) do
      :VIPS_INTERPRETATION_RGB16 -> Operation.colourspace(image, :VIPS_INTERPRETATION_sRGB)
      :VIPS_INTERPRETATION_GREY16 -> Operation.colourspace(image, :VIPS_INTERPRETATION_B_W)
      _eight_bits -> {:ok, image}
    end
  end

  defp fit_stored_side(image) do
    if max(VipsImage.width(image), VipsImage.height(image)) > @stored_side do
      Operation.thumbnail_image(image, @stored_side,
        height: @stored_side,
        size: :VIPS_SIZE_DOWN,
        "no-rotate": true
      )
    else
      {:ok, image}
    end
  end

  defp within_budget(%{width: width, height: height}, _frames)
       when width > @max_side or height > @max_side,
       do: {:error, {:side_too_long, @max_side}}

  defp within_budget(source, 1), do: within(megapixels(source.held), source, 1)

  defp within_budget(%{frames: frames}, _all) when frames > @max_frames,
    do: {:error, :too_many_frames}

  # Every frame of an animation is held at four bytes a pixel, and the encoder
  # holds more for each pixel of one frame, so its frames must be small as well as few.
  defp within_budget(source, frames) do
    within(min(megapixels(4), megapixels(@animation_frame_bytes) * frames), source, frames)
  end

  defp within(megapixels, source, frames) do
    if source.width * source.height * frames > megapixels * 1_000_000,
      do: {:error, {:too_many_pixels, megapixels}},
      else: :ok
  end

  # The megapixels that keep a decoder holding `bytes` for each pixel within its
  # budget. A decoder that holds only a few rows is limited by the pixel budget alone.
  defp megapixels(0), do: div(@max_pixels, 1_000_000)

  defp megapixels(bytes),
    do: min(megapixels(0), div(@decoder_budget, bytes * 1_000_000))

  defp decode(%{loader: loader}, options) do
    with {:ok, image} <- opened(loader.(options ++ ["fail-on": @fail_on])) do
      normalize_color(image)
    end
  end

  defp opened({:ok, {image, _flags}}), do: {:ok, image}
  defp opened({:error, _} = error), do: error

  # Reads the header alone: the size, the frames, and what the decoder will hold.
  #
  # A picture must also reach its own end. The JPEG decoder fails without the
  # end-of-image marker, but the PNG decoder stops at the last row of pixels and
  # never looks for the closing chunk, so that is checked here, as is the length
  # a WebP declares for itself. Complete JPEGs and PNGs may have trailing bytes.
  # Phones append a video or a depth map to some JPEGs.
  defp source(<<0xFF, 0xD8, 0xFF, _::binary>> = binary) do
    with :ok <- JPEG.check_scans(binary),
         {:ok, header, source} <- header(&Operation.jpegload_buffer(binary, &1)) do
      # Scaled by the decoder to the smallest power of two that still covers what is stored.
      shrink = Enum.find([8, 4, 2], 1, &(max(source.width, source.height) >= @stored_side * &1))
      {:ok, %{source | held: jpeg_held(header), shrink: [shrink: shrink]}}
    end
  end

  defp source(<<0x89, "PNG\r\n", 0x1A, "\n", chunks::binary>> = binary) do
    with true <- png_closed?(chunks),
         {:ok, header, source} <- header(&Operation.pngload_buffer(binary, &1)) do
      {:ok, %{source | held: png_held(header)}}
    else
      false -> {:error, :incomplete}
      {:error, _} = error -> error
    end
  end

  defp source(<<"RIFF", size::little-32, "WEBP", chunks::binary>> = binary)
       when byte_size(binary) == size + 8 do
    with {:ok, header, source} <- header(&Operation.webpload_buffer(binary, &1)) do
      scale = min(1.0, @stored_side / max(source.width, source.height))
      {:ok, %{source | held: webp_held(chunks, header), shrink: [scale: scale]}}
    end
  end

  defp source(<<"RIFF", _size::32, "WEBP", _::binary>>), do: {:error, :incomplete}
  defp source(_binary), do: {:error, :unsupported_format}

  defp header(loader) do
    with {:ok, header} <- opened(loader.("fail-on": @fail_on)) do
      frames =
        case VipsImage.header_value(header, "n-pages") do
          {:ok, frames} -> frames
          {:error, _} -> 1
        end

      {:ok, header,
       %{
         loader: loader,
         width: VipsImage.width(header),
         height: VipsImage.height(header),
         frames: frames,
         held: 0,
         shrink: []
       }}
    end
  end

  # A progressive JPEG is decoded from every coefficient at once: two bytes for
  # each sample, and without 4:2:0 subsampling every channel has one for each pixel.
  defp jpeg_held(header) do
    case {flag(header, "jpeg-multiscan"), VipsImage.header_value(header, "jpeg-chroma-subsample")} do
      {0, _subsampling} -> 0
      {_progressive, {:ok, "4:2:0"}} -> 3
      {_progressive, _full_chroma} -> 2 * VipsImage.bands(header)
    end
  end

  # An interlaced PNG arrives in seven passes, so every pixel is held at its own depth.
  defp png_held(header) do
    case flag(header, "interlaced") do
      0 -> 0
      _interlaced -> VipsImage.bands(header) * div(flag(header, "bits-per-sample") + 7, 8)
    end
  end

  # A WebP is decoded whole, and what that holds depends on how it is coded.
  # Measured for each pixel: under two bytes when it is lossy, about four when
  # it is lossless, and about six when it is lossy with transparency or a frame
  # of an animation.
  defp webp_held(chunks, header) do
    case {webp_coding(chunks), VipsImage.bands(header)} do
      {:lossy, 3} -> 2
      {:lossless, _bands} -> 4
      _transparent_or_animated -> 6
    end
  end

  # The first picture chunk says which: `VP8 ` is lossy and `VP8L` lossless.
  # Chunks are padded to an even length, and an animation's are inside its frames.
  defp webp_coding(<<"VP8 ", _::binary>>), do: :lossy
  defp webp_coding(<<"VP8L", _::binary>>), do: :lossless

  defp webp_coding(<<_name::32, length::little-32, rest::binary>>) do
    padded = length + rem(length, 2)

    case rest do
      <<_data::binary-size(^padded), following::binary>> -> webp_coding(following)
      _cut_short -> :other
    end
  end

  defp webp_coding(_no_picture_chunk), do: :other

  defp flag(header, name) do
    case VipsImage.header_value(header, name) do
      {:ok, value} -> value
      {:error, _} -> 0
    end
  end

  # Walks the chunks to a well-formed IEND: no data, and the checksum of its name.
  defp png_closed?(<<0::32, "IEND", 0xAE, 0x42, 0x60, 0x82, _appended::binary>>), do: true

  defp png_closed?(<<length::32, _type::32, _data::binary-size(length), _crc::32, rest::binary>>),
    do: png_closed?(rest)

  defp png_closed?(_cut_short), do: false
end
