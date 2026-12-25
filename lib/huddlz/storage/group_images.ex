defmodule Huddlz.Storage.GroupImages do
  @moduledoc "Group covers. The original keeps its shape; the thumbnail is a 16:9 banner."

  alias Huddlz.Storage.{ImageUpload, Pictures}

  @max_file_size 5 * 1024 * 1024

  @doc """
  Stores the cover and its thumbnail, and returns
  `{:ok, %{storage_path: _, thumbnail_path: _, size_bytes: _}}`.
  """
  def store(source, filename, type, group_id) do
    path = Pictures.generate_path("group_images", group_id, filename)
    ImageUpload.store(source, filename, type, path, :banner, __MODULE__)
  end

  @doc "Like `store/4`, for a group that has not been saved yet."
  def store_pending(source, filename, type), do: store(source, filename, type, "pending")

  defdelegate delete(path), to: Pictures
  defdelegate url(path), to: Pictures

  def max_file_size, do: @max_file_size
  def validate_file_size(size) when size <= @max_file_size, do: :ok
  def validate_file_size(_size), do: {:error, "File too large. Maximum size: 5MB"}
end
