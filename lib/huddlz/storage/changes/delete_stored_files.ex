defmodule Huddlz.Storage.Changes.DeleteStoredFiles do
  @moduledoc """
  Removes a picture's files before its record goes. The original must be
  deleted, or the record stays; a thumbnail that cannot be is left behind.
  """
  use Ash.Resource.Change

  alias Huddlz.Storage.Pictures

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn %{data: picture} = changeset ->
      with {:error, reason} <- Pictures.delete(picture.storage_path) do
        raise "Storage delete failed: #{inspect(reason)}"
      end

      Pictures.delete(picture.thumbnail_path)
      changeset
    end)
  end
end
