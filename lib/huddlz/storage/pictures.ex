defmodule Huddlz.Storage.Pictures do
  @moduledoc """
  One kind of stored picture: where its files go, how its thumbnail is
  cropped and how large an upload may be. `use` it with:

    * `:prefix` — the folder under `/uploads`
    * `:shape` — the thumbnail crop, `:banner` (1280x720) or `:square` (256x256)
    * `:max_file_size` and `:too_large` — the limit in bytes and the error for
      an upload over it, when they differ from `Huddlz.Storage.ImageUpload`'s
  """

  defmacro __using__(opts) do
    quote bind_quoted: [opts: opts] do
      alias Huddlz.Storage
      alias Huddlz.Storage.ImageUpload

      @prefix Keyword.fetch!(opts, :prefix)
      @shape Keyword.fetch!(opts, :shape)
      @max_file_size Keyword.get(opts, :max_file_size, ImageUpload.max_file_size())
      @too_large Keyword.get(opts, :too_large, :too_large)

      @doc """
      Stores the picture and its thumbnail for the record that owns it, and
      returns `{:ok, %{storage_path: _, thumbnail_path: _, size_bytes: _}}`.
      """
      def store(source_path, filename, content_type, owner_id) do
        destination = generate_path(owner_id, filename)
        ImageUpload.store(source_path, filename, content_type, destination, @shape, __MODULE__)
      end

      @doc "Like `store/4`, for a picture whose owner has not been saved yet."
      def store_pending(source_path, filename, content_type),
        do: store(source_path, filename, content_type, "pending")

      def delete(nil), do: :ok
      def delete(path), do: Storage.delete(path)

      def url(nil), do: nil
      def url(path), do: Storage.url(path)

      @doc "A unique path of the form /uploads/{prefix}/{owner_id}/{uuid}.{ext}"
      def generate_path(owner_id, filename) do
        ext = filename |> Path.extname() |> String.downcase()
        "/uploads/#{@prefix}/#{owner_id}/#{Ecto.UUID.generate()}#{ext}"
      end

      defdelegate generate_thumbnail_path(path), to: ImageUpload, as: :thumbnail_path
      defdelegate allowed_extensions(), to: ImageUpload
      defdelegate validate_file_type(content_type), to: ImageUpload

      def max_file_size, do: @max_file_size
      def validate_file_size(size) when size <= @max_file_size, do: :ok
      def validate_file_size(_size), do: {:error, @too_large}
    end
  end
end
