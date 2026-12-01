defmodule Huddlz.Storage.ImageUpload do
  @moduledoc """
  Shared validation and storage for originals with generated JPEG thumbnails.
  Removes a newly stored original if its thumbnail cannot be saved.

  The declared type chooses the format the original is written in, and the stored
  extension follows that format, whatever the filename says.

  Nothing is stored for a picture that would cost too much to decode (see
  `Huddlz.ImageProcessing`) or one whose re-encoded original is over the size
  limit the upload itself was held to.
  """
  @behaviour NimblePool

  alias Huddlz.ImageProcessing
  alias Huddlz.Storage

  @extensions ~w(.jpg .jpeg .png .webp)
  @max_file_size 5_000_000

  def child_spec(_opts) do
    NimblePool.child_spec(worker: {__MODULE__, nil}, name: __MODULE__, pool_size: 1)
  end

  @impl NimblePool
  def init_worker(state), do: {:ok, :slot, state}

  @impl NimblePool
  def handle_checkout(:upload, _from, slot, state), do: {:ok, slot, slot, state}

  def allowed_extensions, do: @extensions
  def max_file_size, do: @max_file_size

  def validate_file_type(type) when type in ~w(image/jpeg image/png image/webp), do: :ok
  def validate_file_type(_), do: {:error, "Invalid file type. Allowed: JPG, PNG, WebP"}
  def validate_file_size(size) when size <= @max_file_size, do: :ok
  def validate_file_size(_), do: {:error, :too_large}

  @doc "What to tell someone whose picture would cost too much to decode."
  def budget_message({:too_many_pixels, megapixels}),
    do: "That picture is too big. Choose one with #{megapixels} megapixels or fewer in total."

  def budget_message({:side_too_long, pixels}),
    do: "Choose a picture at most #{pixels} pixels wide or tall."

  def budget_message(:too_many_frames) do
    "That animation is too long. Choose one with #{ImageProcessing.max_frames()} frames or fewer."
  end

  def budget_message(:too_many_scans),
    do: "That JPEG has too many scans. Save it as a standard JPEG and try again."

  def thumbnail_path(path), do: String.replace(path, ~r/\.\w+$/, "_thumb.jpg")

  @doc """
  Stores the picture at `source` and its thumbnail, cropped to `shape` (`:square`
  or `:banner`), and returns where they are and the size of the full-size picture.
  """
  def store(
        source,
        filename,
        type,
        destination,
        shape,
        validate_size \\ &validate_file_size/1
      ) do
    with :ok <- validate_extension(filename),
         :ok <- validate_file_type(type),
         {:ok, %{size: size}} <- File.stat(source),
         :ok <- validate_size.(size) do
      # Queued callers hold only a file path. The slot covers both storage writes
      # so a slow store cannot leave several encoded pictures waiting in memory.
      NimblePool.checkout!(
        __MODULE__,
        :upload,
        fn _from, slot ->
          result = store_picture(source, type, destination, shape, validate_size)
          # Vix releases native image references when their Elixir terms are collected.
          :erlang.garbage_collect()
          {result, slot}
        end,
        :infinity
      )
    end
  end

  defp store_picture(source, type, destination, shape, validate_size) do
    with {:ok, binary} <- File.read(source),
         {:ok, original, preview} <- prepare(binary, type, shape, validate_size),
         :ok <- validate_size.(byte_size(original)),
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

  # A budget refusal keeps its reason; anything else that could not be read is not a picture.
  defp prepare(binary, type, shape, validate_size) do
    fits? = &(validate_size.(&1) == :ok)

    case ImageProcessing.prepare(binary, type, shape, fits?) do
      {:ok, _original, _preview} = prepared ->
        prepared

      {:error, {reason, _limit}} = refusal when reason in [:side_too_long, :too_many_pixels] ->
        refusal

      {:error, reason} = refusal when reason in [:too_many_frames, :too_many_scans] ->
        refusal

      {:error, _} ->
        {:error, :invalid_image}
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
