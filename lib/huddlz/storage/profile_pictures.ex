defmodule Huddlz.Storage.ProfilePictures do
  @moduledoc "Profile pictures, with square thumbnails."

  alias Huddlz.Storage.{ImageUpload, Pictures}

  @max_file_size 5 * 1024 * 1024

  @doc """
  Stores the picture and its thumbnail, and returns
  `{:ok, %{storage_path: _, thumbnail_path: _, size_bytes: _}}`.
  """
  def store(source, filename, type, user_id) do
    path = generate_path(user_id, filename)
    ImageUpload.store(source, filename, type, path, :square, __MODULE__)
  end

  def generate_path(user_id, filename),
    do: Pictures.generate_path("profile_pictures", user_id, filename)

  defdelegate delete(path), to: Pictures
  defdelegate url(path), to: Pictures
  defdelegate validate_file_type(type), to: ImageUpload

  def max_file_size, do: @max_file_size
  def validate_file_size(size) when size <= @max_file_size, do: :ok
  def validate_file_size(_size), do: {:error, "File too large. Maximum size: 5MB"}
end
