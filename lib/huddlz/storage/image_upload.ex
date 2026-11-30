defmodule Huddlz.Storage.ImageUpload do
  @moduledoc """
  Shared validation and storage for originals with generated JPEG thumbnails.
  Removes a newly stored original if its thumbnail cannot be saved.

  The declared type chooses the format the original is written in, and the stored
  extension follows that format, whatever the filename says.
  """
  alias Huddlz.ImageProcessing
  alias Huddlz.Storage

  @extensions ~w(.jpg .jpeg .png .webp)
  @max_file_size 5_000_000

  def allowed_extensions, do: @extensions
  def max_file_size, do: @max_file_size

  def validate_file_type(type) when type in ~w(image/jpeg image/png image/webp), do: :ok
  def validate_file_type(_), do: {:error, "Invalid file type. Allowed: JPG, PNG, WebP"}
  def validate_file_size(size) when size <= @max_file_size, do: :ok
  def validate_file_size(_), do: {:error, :too_large}

  def thumbnail_path(path), do: String.replace(path, ~r/\.\w+$/, "_thumb.jpg")

  def store(
        source,
        filename,
        type,
        destination,
        thumbnail,
        validate_size \\ &validate_file_size/1
      ) do
    with :ok <- validate_extension(filename),
         :ok <- validate_file_type(type),
         {:ok, %{size: size}} <- File.stat(source),
         :ok <- validate_size.(size),
         {:ok, binary} <- File.read(source),
         {:ok, original, preview} <- prepare_images(binary, type, thumbnail),
         {:ok, extension} <- ImageProcessing.extension(type),
         destination = Path.rootname(destination) <> extension,
         {:ok, _} <- put_binary(original, destination, type) do
      save_thumbnail(preview, destination, byte_size(original))
    end
  end

  defp validate_extension(filename) do
    if String.downcase(Path.extname(filename)) in @extensions,
      do: :ok,
      else: {:error, :invalid_extension}
  end

  defp prepare_images(binary, type, thumbnail) do
    with {:ok, original} <- ImageProcessing.create_original(binary, type),
         {:ok, preview} <- thumbnail.(binary) do
      {:ok, original, preview}
    else
      {:error, _} -> {:error, :invalid_image}
    end
  end

  defp save_thumbnail(binary, destination, size) do
    path = thumbnail_path(destination)

    case put_binary(binary, path, "image/jpeg") do
      {:ok, _} ->
        {:ok, %{storage_path: destination, thumbnail_path: path, size_bytes: size}}

      {:error, reason} ->
        Storage.delete(destination)
        Storage.delete(path)
        {:error, reason}
    end
  end

  defp put_binary(binary, path, type) do
    temp = Path.join(System.tmp_dir!(), "upload_#{Ecto.UUID.generate()}")

    try do
      with :ok <- File.write(temp, binary), do: Storage.put(temp, path, type)
    after
      File.rm(temp)
    end
  end
end
