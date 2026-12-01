defmodule Huddlz.Storage.Local do
  @moduledoc """
  Local filesystem storage adapter for development and testing.
  Keeps existing files in priv/static/uploads for the authorized picture route.

  Paths are expected to start with /uploads/ (e.g., /uploads/profile_pictures/...)
  """

  @behaviour Huddlz.Storage

  @impl true
  def put(source_path, storage_path, _content_type) do
    full_path = full_path(storage_path)

    with :ok <- full_path |> Path.dirname() |> File.mkdir_p(),
         :ok <- File.cp(source_path, full_path) do
      {:ok, storage_path}
    end
  end

  @impl true
  def copy(source_path, destination_path, _content_type) do
    source_full_path = full_path(source_path)
    destination_full_path = full_path(destination_path)

    with :ok <- destination_full_path |> Path.dirname() |> File.mkdir_p(),
         :ok <- File.cp(source_full_path, destination_full_path) do
      {:ok, destination_path}
    end
  end

  @impl true
  def delete(storage_path) do
    full_path = full_path(storage_path)

    case File.rm(full_path) do
      :ok -> :ok
      # File already gone, consider success
      {:error, :enoent} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def read(path), do: File.read(full_path(path))

  @impl true
  def url(storage_path) do
    # Storage path already includes /uploads/ prefix
    storage_path
  end

  @impl true
  def exists?(storage_path) do
    full_path(storage_path) |> File.exists?()
  end

  defp full_path(storage_path) do
    # Storage paths are like /uploads/profile_pictures/...
    # We store them in priv/static/uploads/... so we join with priv/static
    Path.join("priv/static", storage_path)
  end
end
