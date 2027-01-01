defmodule Huddlz.Communities.Huddl.CoverCopy do
  @moduledoc """
  Gives one huddl a copy of another huddl's current cover image.

  The stored files are duplicated so each huddl owns its own cover: removing
  or cleaning up one huddl's image never touches the other's files.
  """

  alias Huddlz.Communities
  alias Huddlz.Communities.HuddlCoverImage
  alias Huddlz.Storage.HuddlCoverImages

  @doc """
  Copies `source_id`'s current cover onto `huddl_id`. A source without a
  cover copies nothing. `opts` are the options for creating the cover record.
  """
  def copy_current(source_id, huddl_id, opts) do
    with_current_copy(source_id, huddl_id, &attach(&1, opts))
  end

  @doc """
  Like `copy_current/3`, in place of the cover `huddl_id` has. A source
  without a cover leaves it as it is.
  """
  def replace_with_current(source_id, huddl_id, opts) do
    with_current_copy(source_id, huddl_id, fn
      nil -> :ok
      cover -> replace(cover, opts)
    end)
  end

  defp replace(cover, opts) do
    replaced =
      Ash.transact(HuddlCoverImage, fn ->
        with {:ok, previous} <-
               Communities.list_huddl_cover_images(cover.huddl_id, authorize?: false),
             :ok <- attach(cover, opts) do
          opts = Keyword.put(opts, :authorize?, false)
          {:ok, Enum.each(previous, &Communities.soft_delete_huddl_cover_image!(&1, opts))}
        end
      end)

    with {:ok, _} <- replaced, do: :ok
  end

  @doc """
  Prepares independent files for a new huddl. The callback returns `:ok`
  when it commits their cover record. A skipped or failed save discards them.
  """
  def with_current_copy(source_id, huddl_id, save) do
    with_current_copy(source_id, huddl_id, huddl_id, save)
  end

  def with_current_copy(source_id, huddl_id, destination, save) do
    with {:ok, images} <- Communities.list_huddl_cover_images(source_id, authorize?: false) do
      with_copy(List.first(images), huddl_id, destination, save)
    end
  end

  @doc """
  Copies the cover image `image_id` onto `huddl_id`, whether or not it is
  still its huddl's current cover. No image, or one that no longer exists,
  copies nothing.
  """
  def copy(nil, _huddl_id, _opts), do: :ok

  def copy(image_id, huddl_id, opts) do
    with {:ok, image} <-
           Ash.get(HuddlCoverImage, image_id, authorize?: false, not_found_error?: false) do
      with_copy(image, huddl_id, huddl_id, &attach(&1, opts))
    end
  end

  def attach(nil, _opts), do: :ok

  def attach(attrs, opts) do
    with {:ok, _image} <-
           HuddlCoverImage
           |> Ash.Changeset.for_create(:create, attrs, opts)
           |> Ash.create(authorize?: false) do
      :ok
    end
  end

  defp with_copy(nil, _huddl_id, _destination, save), do: save.(nil)

  defp with_copy(image, huddl_id, destination, save) do
    with {:ok, attrs} <- HuddlCoverImages.duplicate(image, destination) do
      save_copy(Map.put(attrs, :huddl_id, huddl_id), save)
    end
  end

  defp save_copy(attrs, save) do
    case save.(attrs) do
      :ok ->
        :ok

      other ->
        discard(attrs)
        other
    end
  rescue
    error ->
      discard(attrs)
      reraise error, __STACKTRACE__
  end

  defp discard(attrs) do
    HuddlCoverImages.delete(attrs.storage_path)
    HuddlCoverImages.delete(attrs.thumbnail_path)
  end
end
