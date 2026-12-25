defmodule Huddlz.Storage.Pictures do
  @moduledoc "What every kind of stored picture does the same way."

  alias Huddlz.Storage

  @doc "A unique path of the form /uploads/{folder}/{owner_id}/{uuid}.{ext}"
  def generate_path(folder, owner_id, filename) do
    ext = filename |> Path.extname() |> String.downcase()
    "/uploads/#{folder}/#{owner_id}/#{Ecto.UUID.generate()}#{ext}"
  end

  def delete(nil), do: :ok
  def delete(path), do: Storage.delete(path)

  def url(nil), do: nil
  def url(path), do: Storage.url(path)
end
