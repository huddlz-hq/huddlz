defmodule Huddlz.ImageProcessing do
  @moduledoc """
  Decodes, re-encodes and resizes uploaded pictures.

  A picture is read only when its leading bytes mark it as a JPEG, PNG or WebP,
  and only by that format's own loader, so no other loader libvips ships is
  reachable from an upload.
  """

  alias Vix.Vips.Image, as: VipsImage
  alias Vix.Vips.Operation

  @thumbnail_size 256
  @banner_width 1280
  @banner_height 720

  @suffixes %{"image/jpeg" => ".jpg", "image/png" => ".png", "image/webp" => ".webp"}

  @doc "The extension a picture written as `type` is stored under."
  def extension(type), do: Map.fetch(@suffixes, type)

  @doc """
  Encodes the full-size picture as `type`, whatever format the source is in, with
  its orientation baked in and camera metadata removed.
  """
  def create_original(binary, type) do
    with {:ok, suffix} <- extension(type),
         {:ok, upright} <- upright_original(binary, type) do
      encode(upright, suffix, 92)
    else
      :error -> {:error, :unsupported_type}
      {:error, _} = error -> error
    end
  end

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
  defp load(<<0xFF, 0xD8, 0xFF, _::binary>> = binary, _frames),
    do: loaded(Operation.jpegload_buffer(binary, "fail-on": @fail_on))

  defp load(<<0x89, "PNG\r\n", 0x1A, "\n", _::binary>> = binary, _frames),
    do: loaded(Operation.pngload_buffer(binary, "fail-on": @fail_on))

  defp load(<<"RIFF", _size::32, "WEBP", _::binary>> = binary, frames),
    do: loaded(Operation.webpload_buffer(binary, n: frames, "fail-on": @fail_on))

  defp load(_binary, _frames), do: {:error, :unsupported_format}

  defp loaded({:ok, {image, _flags}}), do: {:ok, image}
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
