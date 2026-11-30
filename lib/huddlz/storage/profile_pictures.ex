defmodule Huddlz.Storage.ProfilePictures do
  @moduledoc """
  High-level helper for profile picture storage operations.
  Handles path generation, validation, thumbnail creation, and storage.
  """

  alias Huddlz.ImageProcessing
  alias Huddlz.Storage
  alias Huddlz.Storage.ImageUpload

  @prefix "profile_pictures"
  @max_file_size 5 * 1024 * 1024

  @doc """
  Store a profile picture for a user from a source file path.
  Creates a thumbnail and stores both original and thumbnail.
  Returns {:ok, %{storage_path: ..., thumbnail_path: ..., size_bytes: ...}} or {:error, reason}.

  ## Parameters
  - source_path: Path to the temp file from upload
  - original_filename: Original filename from the client
  - content_type: MIME type of the file
  - user_id: ID of the user who owns the picture
  """
  def store(source_path, original_filename, content_type, user_id) do
    ImageUpload.store(
      source_path,
      original_filename,
      content_type,
      generate_path(user_id, original_filename),
      &ImageProcessing.create_thumbnail/1,
      &validate_file_size/1
    )
  end

  @doc """
  Delete a profile picture by its storage path.
  """
  def delete(path) when is_binary(path) do
    Storage.delete(path)
  end

  def delete(nil), do: :ok

  @doc """
  Get the public URL for a profile picture path.
  """
  def url(nil), do: nil
  def url(path), do: Storage.url(path)

  @doc """
  Generate a unique storage path for a profile picture.
  Format: /uploads/profile_pictures/{user_id}/{uuid}.{ext}
  """
  def generate_path(user_id, original_filename) do
    ext = Path.extname(original_filename) |> String.downcase()
    uuid = Ecto.UUID.generate()
    "/uploads/#{@prefix}/#{user_id}/#{uuid}#{ext}"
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
