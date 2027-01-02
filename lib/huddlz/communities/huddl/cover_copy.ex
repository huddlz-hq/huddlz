defmodule Huddlz.Communities.Huddl.CoverCopy do
  @moduledoc """
  Gives huddlz a copy of another huddl's current cover image.

  The stored files are duplicated so each huddl owns its own cover: removing
  or cleaning up one huddl's image never touches the other's files.
  """

  alias Huddlz.Communities
  alias Huddlz.Communities.HuddlCoverImage
  alias Huddlz.Storage.HuddlCoverImages

  require Ash.Query

  @doc """
  Puts a copy of `source_id`'s current cover on each of `huddl_ids`, in place of
  the cover it has. A source without a cover changes nothing. `opts` are the
  options for saving the cover records.

  Copies several at a time: the page waits 30 seconds for a save, and a series
  can have a hundred dates.
  """
  def copy_current(source_id, huddl_ids, opts) do
    with {:ok, [image | _]} <- Communities.list_huddl_cover_images(source_id, authorize?: false),
         {:ok, covers} <- duplicate_all(image, huddl_ids) do
      replace_all(covers, huddl_ids, opts)
    else
      {:ok, []} -> :ok
      {:error, error} -> {:error, error}
    end
  end

  @doc """
  Prepares independent files for a new huddl. The callback returns `:ok`
  when it commits their cover record. A skipped or failed save discards them.
  """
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

  defp replace_all(covers, huddl_ids, opts) do
    opts = Keyword.put(opts, :authorize?, false)

    HuddlCoverImage
    |> Ash.Query.filter(huddl_id in ^huddl_ids and is_nil(deleted_at))
    |> Ash.bulk_update!(:soft_delete, %{}, [strategy: :stream] ++ opts)

    Ash.bulk_create!(covers, HuddlCoverImage, :create, opts)
    :ok
  end

  defp with_copy(nil, _huddl_id, _destination, save), do: save.(nil)

  defp with_copy(image, huddl_id, destination, save) do
    with {:ok, cover} <- duplicate(image, huddl_id, destination), do: save_copy(cover, save)
  end

  defp duplicate_all(image, huddl_ids) do
    {copied, failed} =
      huddl_ids
      |> several_at_a_time(&duplicate(image, &1, &1))
      |> Enum.split_with(&match?({:ok, _cover}, &1))

    covers = Enum.map(copied, fn {:ok, cover} -> cover end)

    if failed == [] do
      {:ok, covers}
    else
      several_at_a_time(covers, &discard/1)
      hd(failed)
    end
  end

  defp several_at_a_time(items, fun) do
    items
    |> Task.async_stream(fun, max_concurrency: 8, timeout: :infinity)
    |> Enum.map(fn {:ok, result} -> result end)
  end

  defp duplicate(image, huddl_id, destination) do
    with {:ok, attrs} <- HuddlCoverImages.duplicate(image, destination),
         do: {:ok, Map.put(attrs, :huddl_id, huddl_id)}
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
