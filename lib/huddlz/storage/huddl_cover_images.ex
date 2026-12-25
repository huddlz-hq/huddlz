defmodule Huddlz.Storage.HuddlCoverImages do
  @moduledoc "Huddl covers, stored as 16:9 banners for card layouts and hero sections."
  use Huddlz.Storage.Pictures, prefix: "huddl_cover_images", shape: :banner

  alias Huddlz.Storage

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
