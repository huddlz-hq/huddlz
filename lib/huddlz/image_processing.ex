defmodule Huddlz.ImageProcessing do
  @moduledoc """
  Image processing utilities for resizing and optimizing uploads.
  """

  alias Vix.Vips.Image, as: VipsImage
  alias Vix.Vips.Operation

  @thumbnail_size 256
  @banner_width 1280
  @banner_height 720

  @suffixes %{"image/jpeg" => ".jpg", "image/png" => ".png", "image/webp" => ".webp"}

  @doc "Encodes the full-size picture with its orientation baked in and camera metadata removed."
  def create_original(binary, type) do
    with {:ok, suffix} <- Map.fetch(@suffixes, type),
         {:ok, upright} <- upright_original(binary, type) do
      encode(upright, suffix, 92)
    else
      :error -> {:error, :unsupported_type}
      {:error, _} = error -> error
    end
  end

  # Preserve all frames only when both the source and destination support animation.
  defp upright_original(<<"RIFF", _size::32, "WEBP", _::binary>> = binary, "image/webp") do
    with {:ok, image} <- Image.from_binary(binary, pages: :all) do
      Image.map_join_pages(image, &autorotate/1)
    end
  end

  defp upright_original(binary, _type) do
    with {:ok, image} <- Image.from_binary(binary), do: autorotate(image)
  end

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
    with {:ok, image} <- Image.from_binary(binary),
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
