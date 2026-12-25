defmodule Huddlz.Storage.HuddlCoverImages do
  @moduledoc "Huddl covers. The original keeps its shape; the thumbnail is a 16:9 banner."

  alias Huddlz.Storage
  alias Huddlz.Storage.{ImageUpload, Pictures}

  @doc """
  Stores the cover and its thumbnail, and returns
  `{:ok, %{storage_path: _, thumbnail_path: _, size_bytes: _}}`.
  """
  def store(source, filename, type, huddl_id),
    do: ImageUpload.store(source, filename, type, generate_path(huddl_id, filename), :banner)

  @doc "Like `store/4`, for a huddl that has not been saved yet."
  def store_pending(source, filename, type), do: store(source, filename, type, "pending")

  defdelegate delete(path), to: Pictures
  defdelegate url(path), to: Pictures
  defdelegate generate_thumbnail_path(path), to: ImageUpload, as: :thumbnail_path
  defdelegate max_file_size(), to: ImageUpload
  defdelegate validate_file_size(size), to: ImageUpload

  defp generate_path(huddl_id, filename),
    do: Pictures.generate_path("huddl_cover_images", huddl_id, filename)

  @doc """
  Copy a stored huddl image and its thumbnail to paths owned by another huddl.

  Returns metadata suitable for creating a `HuddlCoverImage` record. If either copy
  fails, any destination file already written is removed.
  """
  def duplicate(%{thumbnail_path: source_thumbnail} = image, destination)
      when is_binary(source_thumbnail) and source_thumbnail != "" do
    # The stored extension names the format written, which the filename may not.
    storage_path = duplicate_path(destination, image.storage_path)
    thumbnail_path = generate_thumbnail_path(storage_path)

    with {:ok, _path} <- Storage.copy(image.storage_path, storage_path, image.content_type),
         {:ok, _path} <- Storage.copy(source_thumbnail, thumbnail_path, "image/jpeg") do
      {:ok,
       %{
         filename: image.filename,
         content_type: image.content_type,
         size_bytes: image.size_bytes,
         storage_path: storage_path,
         thumbnail_path: thumbnail_path
       }}
    else
      {:error, reason} ->
        delete(storage_path)
        delete(thumbnail_path)
        {:error, reason}
    end
  end

  def duplicate(_image, _destination), do: {:error, :missing_thumbnail}

  # A retry reuses its abandoned copies. Competing jobs stage separate files
  # so a skipped date can discard its own copies without touching the winner.
  defp duplicate_path({:series_slot, job_id, starts_at}, filename) do
    ext = filename |> Path.extname() |> String.downcase()
    "/uploads/huddl_cover_images/series/#{job_id}/#{DateTime.to_unix(starts_at)}#{ext}"
  end

  defp duplicate_path(huddl_id, filename), do: generate_path(huddl_id, filename)
end
