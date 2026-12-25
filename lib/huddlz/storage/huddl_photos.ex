defmodule Huddlz.Storage.HuddlPhotos do
  @moduledoc """
  Post-huddl gallery uploads. Grid thumbnails are square crops; the lightbox
  shows the original.
  """

  alias Huddlz.Storage.{ImageUpload, Pictures}

  @doc """
  Stores the photo and its thumbnail, and returns
  `{:ok, %{storage_path: _, thumbnail_path: _, size_bytes: _}}`.
  """
  def store(source, filename, type, huddl_id) do
    path = Pictures.generate_path("huddl_photos", huddl_id, filename)
    ImageUpload.store(source, filename, type, path, :square)
  end

  defdelegate delete(path), to: Pictures
  defdelegate url(path), to: Pictures
  defdelegate allowed_extensions(), to: ImageUpload
  defdelegate max_file_size(), to: ImageUpload
  defdelegate validate_file_size(size), to: ImageUpload
end
