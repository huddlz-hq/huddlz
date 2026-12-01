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
  alias Huddlz.ImageProcessing.Decoder
  alias Huddlz.Storage

  @extensions ~w(.jpg .jpeg .png .webp)
  @max_file_size 5_000_000

  def child_spec(_opts) do
    NimblePool.child_spec(worker: {__MODULE__, nil}, name: __MODULE__, pool_size: 1)
  end

  @impl NimblePool
  def init_worker(standby) when is_pid(standby) do
    if Process.alive?(standby),
      do: {:ok, Decoder.Standby.take(standby), standby},
      else: init_worker(nil)
  end

  def init_worker(nil) do
    {:ok, standby} = Decoder.Standby.start_link()
    {:ok, Decoder.Standby.take(standby), standby}
  end

  @impl NimblePool
  def terminate_worker(_reason, decoder, state) do
    Decoder.stop(decoder)
    {:ok, state}
  end

  @impl NimblePool
  def handle_checkin(:discard, _from, _decoder, state), do: {:remove, :decoder_stopped, state}
  def handle_checkin(decoder, _from, decoder, state), do: {:ok, decoder, state}

  @impl NimblePool
  def handle_checkout(:upload, _from, decoder, state) do
    if Process.alive?(decoder.peer),
      do: {:ok, decoder, decoder, state},
      else: {:remove, :decoder_stopped, state}
  end

  @impl NimblePool
  def handle_info({:EXIT, peer, _reason}, %Decoder{peer: peer}), do: {:remove, :decoder_stopped}
  def handle_info(_message, decoder), do: {:ok, decoder}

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

  def budget_message(:decode_timeout),
    do: "That picture took too long to process. Try a smaller picture."

  def budget_message(:upload_busy), do: "Picture uploads are busy. Please try again."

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
        limits \\ __MODULE__
      ) do
    with :ok <- validate_extension(filename),
         :ok <- validate_file_type(type),
         {:ok, %{size: size}} <- File.stat(source),
         :ok <- limits.validate_file_size(size) do
      checkout(fn decoder -> store_picture(decoder, source, type, destination, shape, limits) end)
    end
  end

  # Queued callers hold only a file path. The slot covers both storage writes.
  defp checkout(store) do
    timeout = Application.get_env(:huddlz, :picture_checkout_timeout, 3_000)

    NimblePool.checkout!(
      __MODULE__,
      :upload,
      fn _from, decoder ->
        case store.(decoder) do
          {:error, :decode_timeout} = refusal -> {refusal, :discard}
          {:error, :decoder_stopped} -> {{:error, :invalid_image}, :discard}
          result -> {result, decoder}
        end
      end,
      timeout
    )
  catch
    :exit, {:timeout, {NimblePool, :checkout, [__MODULE__]}} -> {:error, :upload_busy}
  end

  defp store_picture(decoder, source, type, destination, shape, limits) do
    with {:ok, size} <- Decoder.prepare(decoder, source, type, shape, limits),
         {:ok, extension} <- ImageProcessing.extension(type),
         destination = Path.rootname(destination) <> extension,
         {:ok, _} <- Storage.put(decoder.original, destination, type) do
      save_thumbnail(decoder.thumbnail, destination, size)
    end
  after
    # Plug also removes the decoder's files when its VM stops.
    File.rm(decoder.original)
    File.rm(decoder.thumbnail)
  end

  defp validate_extension(filename) do
    if String.downcase(Path.extname(filename)) in @extensions,
      do: :ok,
      else: {:error, :invalid_extension}
  end

  defp save_thumbnail(thumbnail, destination, size) do
    path = thumbnail_path(destination)

    case Storage.put(thumbnail, path, "image/jpeg") do
      {:ok, _} ->
        {:ok, %{storage_path: destination, thumbnail_path: path, size_bytes: size}}

      {:error, reason} ->
        Storage.delete(destination)
        Storage.delete(path)
        {:error, reason}
    end
  end
end
