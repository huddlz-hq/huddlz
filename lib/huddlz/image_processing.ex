defmodule Huddlz.ImageProcessing do
  @moduledoc """
  Decodes, re-encodes and resizes uploaded pictures.

  A picture is read only when its leading bytes mark it as a JPEG, PNG or WebP,
  and only by that format's own loader, so no other loader libvips ships is
  reachable from an upload.

  A few kilobytes can describe billions of pixels, so every picture is measured
  from its header, which libvips reads without decoding, and refused before any
  pixel is decoded if it is over a budget:

    * 50 megapixels in all, counting every frame that will be decoded. That
      admits the 48 and 50 megapixel photos phones take and keeps one decode to
      150 MB of 8-bit RGB (200 MB with transparency), which libvips holds in a
      temporary file instead of memory once it passes 100 MB.
    * 300 frames, a ten second loop at 30 frames a second. Each frame is turned
      upright on its own, so a long run of tiny frames costs time the pixel
      budget does not count.
  """

  alias Vix.Vips.Image, as: VipsImage
  alias Vix.Vips.Operation

  @thumbnail_size 256
  @banner_width 1280
  @banner_height 720

  @max_pixels 50_000_000
  @max_frames 300

  # The full-size picture is written at the first of these that fits.
  @original_qualities [92, 84, 76]

  @suffixes %{"image/jpeg" => ".jpg", "image/png" => ".png", "image/webp" => ".webp"}

  @doc "The most pixels a picture may decode to, counting every frame decoded."
  def max_pixels, do: @max_pixels

  @doc "The most frames an animation may have when all of them are kept."
  def max_frames, do: @max_frames

  @doc "The extension a picture written as `type` is stored under."
  def extension(type), do: Map.fetch(@suffixes, type)

  @doc """
  Encodes the full-size picture as `type`, whatever format the source is in, with
  its orientation baked in and camera metadata removed.

  A picture saved at a low quality grows when it is written at a higher one, so
  `fits?` is asked about each encoding's size in bytes and the quality is lowered
  until it agrees. PNG is lossless and is written once. When nothing fits, the
  smallest encoding is returned for the caller to refuse.

  Returns `{:error, :too_many_pixels}` or `{:error, :too_many_frames}` for a
  picture over a decoding budget.
  """
  def create_original(binary, type, fits? \\ fn _bytes -> true end) do
    with {:ok, suffix} <- extension(type),
         {:ok, upright} <- upright_original(binary, type) do
      encode_to_fit(upright, suffix, fits?)
    else
      :error -> {:error, :unsupported_type}
      {:error, _} = error -> error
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

  # Preserve all frames only when both the source and destination support animation.
  defp upright_original(<<"RIFF", _size::32, "WEBP", _::binary>> = binary, "image/webp") do
    with {:ok, image} <- load(binary, -1) do
      Image.map_join_pages(image, &autorotate/1)
    end
  end

  defp upright_original(binary, _type) do
    with {:ok, image} <- load(binary, 1), do: autorotate(image)
  end

  # A picture that is cut short or that its decoder reports as damaged fails to
  # decode instead of coming back with the missing rows filled in. Decoder
  # warnings do not fail it: cameras write JPEGs that decode whole with warnings.
  @fail_on :VIPS_FAIL_ON_ERROR

  # `frames` is the number of WebP frames to read, -1 for all of them.
  #
  # A picture must also reach its own end. The JPEG decoder fails without the
  # end-of-image marker, but the PNG decoder stops at the last row of pixels and
  # never looks for the closing chunk, so that is checked here, as is the length
  # a WebP declares for itself. Bytes after the end are left unread: phones append
  # a video or a depth map to a complete JPEG.
  defp load(<<0xFF, 0xD8, 0xFF, _::binary>> = binary, _frames),
    do: loaded(Operation.jpegload_buffer(binary, "fail-on": @fail_on))

  defp load(<<0x89, "PNG\r\n", 0x1A, "\n", chunks::binary>> = binary, _frames) do
    if png_closed?(chunks),
      do: loaded(Operation.pngload_buffer(binary, "fail-on": @fail_on)),
      else: {:error, :incomplete}
  end

  defp load(<<"RIFF", size::little-32, "WEBP", _::binary>> = binary, frames)
       when byte_size(binary) >= size + 8,
       do: loaded(Operation.webpload_buffer(binary, n: frames, "fail-on": @fail_on))

  defp load(<<"RIFF", _size::32, "WEBP", _::binary>>, _frames), do: {:error, :incomplete}
  defp load(_binary, _frames), do: {:error, :unsupported_format}

  # Walks the chunks to a well-formed IEND: no data, and the checksum of its name.
  defp png_closed?(<<0::32, "IEND", 0xAE, 0x42, 0x60, 0x82, _appended::binary>>), do: true

  defp png_closed?(<<length::32, _type::32, _data::binary-size(length), _crc::32, rest::binary>>),
    do: png_closed?(rest)

  defp png_closed?(_cut_short), do: false

  # Loading reads the header alone, so the budgets are checked before any decoding.
  defp loaded({:ok, {image, _flags}}) do
    height = VipsImage.height(image)

    frames =
      case VipsImage.header_value(image, "page-height") do
        {:ok, frame_height} -> div(height, frame_height)
        {:error, _} -> 1
      end

    cond do
      frames > @max_frames -> {:error, :too_many_frames}
      VipsImage.width(image) * height > @max_pixels -> {:error, :too_many_pixels}
      true -> {:ok, image}
    end
  end

  defp loaded({:error, _} = error), do: error

  defp autorotate(image) do
    with {:ok, {upright, _flags}} <- Image.autorotate(image), do: {:ok, upright}
  end

  defp normalize_color(image) do
    case VipsImage.header_value(image, "icc-profile-data") do
      {:ok, _profile} -> Operation.icc_transform(image, "srgb", embedded: true)
      {:error, _} -> {:ok, image}
    end
  end

  @doc """
  Creates a square thumbnail from the given image binary.
  Returns {:ok, thumbnail_binary} or {:error, reason}.

  The thumbnail is always output as JPEG at 85% quality for optimal file size.
  Used for profile pictures and other square avatar-style images.
  """
  def create_thumbnail(image_binary) do
    thumbnail(image_binary, @thumbnail_size)
  end

  @doc """
  Creates a banner thumbnail (16:9 aspect ratio) from the given image binary.
  Returns {:ok, thumbnail_binary} or {:error, reason}.

  Default size is 1280x720 (720p) which provides good quality for retina displays
  while keeping file sizes reasonable (~80-150KB).

  The thumbnail is always output as JPEG at 85% quality for optimal file size.
  Used for group images, huddl banners, and other wide-format images.
  """
  def create_banner_thumbnail(image_binary, width \\ @banner_width, height \\ @banner_height) do
    thumbnail(image_binary, "#{width}x#{height}")
  end

  defp thumbnail(binary, dimensions) do
    with {:ok, image} <- load(binary, 1),
         {:ok, thumbnail} <- Image.thumbnail(image, dimensions, crop: :center) do
      encode(thumbnail, ".jpg", 85)
    end
  end

  defp encode(image, suffix, quality) do
    with {:ok, normalized} <- normalize_color(image) do
      Image.write(normalized, :memory, suffix: suffix, quality: quality, strip_metadata: true)
    end
  end
end
