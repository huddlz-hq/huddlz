defmodule Huddlz.Storage.PictureAccess do
  @moduledoc """
  Resolves a stored original or thumbnail through the current picture record
  and the same actor-scoped reads as its page. Assigned eager uploads retain
  their pending object key, so the record determines which parent owns it.
  """
  require Ash.Query

  alias Huddlz.Accounts
  alias Huddlz.Accounts.{ProfilePicture, User}
  alias Huddlz.Communities
  alias Huddlz.Communities.{GroupImage, HuddlCoverImage, HuddlPhoto}

  @pictures %{
    "group_images" => GroupImage,
    "huddl_cover_images" => HuddlCoverImage,
    "huddl_images" => HuddlCoverImage,
    "huddl_photos" => HuddlPhoto,
    "profile_pictures" => ProfilePicture
  }

  def resolve(kind, directory, filename, actor) do
    path = "/uploads/#{kind}/#{directory}/#{filename}"

    with {:ok, resource} <- Map.fetch(@pictures, kind),
         true <- Regex.match?(~r/\A[a-zA-Z0-9_-]+\z/, directory),
         true <- Regex.match?(~r/\A[a-zA-Z0-9_-]+\.(?:jpg|jpeg|png|webp)\z/, filename),
         {:ok, %{} = picture} <- find_picture(resource, path, actor),
         access when access in [:private, :public] <- visibility(picture, actor) do
      type = if picture.thumbnail_path == path, do: "image/jpeg", else: picture.content_type
      {:ok, path, type, access}
    else
      _ -> :unavailable
    end
  end

  defp find_picture(resource, path, actor) do
    resource
    |> Ash.Query.for_read(:read, %{}, actor: actor)
    |> Ash.Query.filter(storage_path == ^path or thumbnail_path == ^path)
    |> Ash.read_one(authorize?: true)
  end

  defp visibility(%{deleted_at: deleted_at}, _actor) when not is_nil(deleted_at), do: :unavailable

  defp visibility(%ProfilePicture{id: id, user_id: user_id}, actor) do
    case Accounts.get_current_profile_picture(user_id, actor: actor, load: [:user]) do
      {:ok, %{id: ^id, user: %{deleted_at: nil, suspended_at: nil}}} -> :public
      {:ok, %{id: ^id, user: %{deleted_at: nil}}} -> if User.admin?(actor), do: :private
      _ -> :unavailable
    end
  end

  defp visibility(%GroupImage{group_id: nil} = picture, actor), do: pending_access(picture, actor)

  defp visibility(%HuddlCoverImage{huddl_id: nil} = picture, actor),
    do: pending_access(picture, actor)

  defp visibility(%GroupImage{id: id, group_id: group_id}, actor) do
    case Communities.get_current_group_image(group_id, actor: actor, load: [:group]) do
      {:ok, %{id: ^id, group: %{is_public: true, archived_at: nil}}} -> :public
      {:ok, %{id: ^id}} -> :private
      _ -> :unavailable
    end
  end

  defp visibility(%HuddlCoverImage{id: id, huddl_id: huddl_id}, actor) do
    case Communities.get_huddl(huddl_id, actor: actor, load: [:current_cover_image_id]) do
      {:ok, %{current_cover_image_id: ^id, is_publicly_visible: true}} -> :public
      {:ok, %{current_cover_image_id: ^id}} -> :private
      _ -> :unavailable
    end
  end

  # The photo read already enforced gallery eligibility. Opening the gallery
  # also requires access to the parent huddl, including its current group.
  defp visibility(%HuddlPhoto{huddl_id: id}, actor) do
    if match?({:ok, %{id: ^id}}, Communities.get_huddl(id, actor: actor)), do: :private
  end

  defp pending_access(%{uploaded_by_id: id, pending_group_id: nil}, %{id: id}), do: :private

  defp pending_access(%{uploaded_by_id: id, pending_group_id: group_id}, %{id: id} = actor) do
    if match?(
         {:ok, %{user_id: ^id}},
         Communities.get_membership_in_group(group_id, actor: actor)
       ),
       do: :private
  end

  defp pending_access(_picture, _actor), do: :unavailable
end
