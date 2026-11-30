defmodule Huddlz.Storage.GroupImages do
  @moduledoc """
  High-level helper for group image storage operations.
  Handles path generation, validation, thumbnail creation, and storage.

  Group images are stored as 16:9 banners (1280x720) for optimal display
  in card layouts and hero sections.
  """

  alias Huddlz.ImageProcessing
  alias Huddlz.Storage
  alias Huddlz.Storage.ImageUpload

  @prefix "group_images"
  @max_file_size 5 * 1024 * 1024

  @doc """
  Store a group image from a source file path.
  Creates a thumbnail and stores both original and thumbnail.
  Returns {:ok, %{storage_path: ..., thumbnail_path: ..., size_bytes: ...}} or {:error, reason}.

  ## Parameters
  - source_path: Path to the temp file from upload
  - original_filename: Original filename from the client
  - content_type: MIME type of the file
  - group_id: ID of the group that owns the image
  """
  def store(source_path, original_filename, content_type, group_id) do
    ImageUpload.store(
      source_path,
      original_filename,
      content_type,
      generate_path(group_id, original_filename),
      &ImageProcessing.create_banner_thumbnail/1,
      &validate_file_size/1
    )
  end

  @doc """
  Store a pending group image (no group_id yet).
  Creates a thumbnail and stores both original and thumbnail in a pending path.
  Returns {:ok, %{storage_path: ..., thumbnail_path: ..., size_bytes: ...}} or {:error, reason}.

  ## Parameters
  - source_path: Path to the temp file from upload
  - original_filename: Original filename from the client
  - content_type: MIME type of the file
  """
  def store_pending(source_path, original_filename, content_type) do
    ImageUpload.store(
      source_path,
      original_filename,
      content_type,
      generate_pending_path(original_filename),
      &ImageProcessing.create_banner_thumbnail/1,
      &validate_file_size/1
    )
  end

  @doc """
  Delete a group image by its storage path.
  """
  def delete(path) when is_binary(path) do
    Storage.delete(path)
  end

  def delete(nil), do: :ok

  @doc """
  Get the public URL for a group image path.
  """
  def url(nil), do: nil
  def url(path), do: Storage.url(path)

  @doc """
  Generate a unique storage path for a group image.
  Format: /uploads/group_images/{group_id}/{uuid}.{ext}
  """
  def generate_path(group_id, original_filename) do
    ext = Path.extname(original_filename) |> String.downcase()
    uuid = Ecto.UUID.generate()
    "/uploads/#{@prefix}/#{group_id}/#{uuid}#{ext}"
  end

  @doc """
  Generate a unique storage path for a pending group image.
  Format: /uploads/group_images/pending/{uuid}.{ext}
  """
  def generate_pending_path(original_filename) do
    ext = Path.extname(original_filename) |> String.downcase()
    uuid = Ecto.UUID.generate()
    "/uploads/#{@prefix}/pending/#{uuid}#{ext}"
  end

  @doc """
  Generate the thumbnail path from an original storage path.
  Replaces the extension with _thumb.jpg
  """
  defdelegate generate_thumbnail_path(original_path), to: ImageUpload, as: :thumbnail_path

  @doc """
  Returns the list of allowed file extensions.
  """
  defdelegate allowed_extensions(), to: ImageUpload

  @doc """
  Returns the maximum file size in bytes.
  """
  def max_file_size, do: @max_file_size

  @doc """
  Validates that the content type is an allowed image type.
  """
  defdelegate validate_file_type(content_type), to: ImageUpload

  @doc """
  Validates that the file size is within the allowed limit.
  """
  def validate_file_size(size_bytes) when size_bytes <= @max_file_size, do: :ok
  def validate_file_size(_), do: {:error, "File too large. Maximum size: 5MB"}
end
