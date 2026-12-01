defmodule HuddlzWeb.PictureControllerTest do
  use HuddlzWeb.ConnCase, async: true

  alias Huddlz.Accounts
  alias Huddlz.Communities

  setup do
    owner = generate(user())
    group = generate(group(owner_id: owner.id, actor: owner, is_public: true))
    # Leave the bytes available throughout. Retiring a picture takes effect
    # independently of the queue that eventually removes the two objects.
    Mox.stub(Huddlz.MockStorage, :read, fn _path -> {:ok, "picture bytes"} end)
    %{owner: owner, group: group}
  end

  test "a public group cover revalidates against the current group and current cover", %{
    group: group,
    owner: owner
  } do
    attrs = attrs("group_images", group.id)
    picture = Communities.create_group_image!(Map.put(attrs, :group_id, group.id), actor: owner)

    first = get(build_conn(), picture.thumbnail_path)
    assert response(first, 200) == "picture bytes"
    assert ["public, no-cache, must-revalidate"] == get_resp_header(first, "cache-control")
    signed_in = get(login(build_conn(), owner), picture.thumbnail_path)
    assert get_resp_header(first, "cache-control") == get_resp_header(signed_in, "cache-control")
    assert [] == get_resp_header(first, "set-cookie")
    [etag] = get_resp_header(first, "etag")
    cached = put_req_header(build_conn(), "if-none-match", etag)
    assert response(get(cached, picture.thumbnail_path), 304) == ""

    Ash.Seed.update!(group, %{is_public: false})
    assert response(get(cached, picture.thumbnail_path), 404) == ""
    assert response(get(login(build_conn(), owner), picture.storage_path), 200) == "picture bytes"

    api = HuddlzWeb.ApiCase.authenticated_conn(build_conn(), owner)
    assert response(get(api, picture.storage_path), 200) == "picture bytes"

    with_other_bearer =
      login(build_conn(), owner) |> HuddlzWeb.ApiCase.authenticated_conn(generate(user()))

    assert response(get(with_other_bearer, picture.storage_path), 404) == ""

    Communities.soft_delete_group_image!(picture, actor: owner)
    assert response(get(login(build_conn(), owner), picture.storage_path), 404) == ""
  end

  test "a legacy huddl cover follows its huddl from draft through public cancellation", %{
    group: group,
    owner: owner
  } do
    huddl = generate(huddl(group_id: group.id, creator_id: owner.id, draft: true))

    picture =
      Communities.create_huddl_cover_image!(
        Map.put(attrs("huddl_images", huddl.id), :huddl_id, huddl.id),
        actor: owner
      )

    member = generate(user())
    generate(group_member(group_id: group.id, user_id: member.id, role: :member, actor: owner))

    assert response(get(login(build_conn(), owner), picture.thumbnail_path), 200) ==
             "picture bytes"

    assert response(get(login(build_conn(), member), picture.thumbnail_path), 404) == ""
    assert response(get(build_conn(), picture.storage_path), 404) == ""

    published = Communities.publish_huddl!(huddl, actor: owner)
    assert response(get(build_conn(), picture.storage_path), 200) == "picture bytes"
    Communities.cancel_huddl!(published, nil, actor: owner)
    assert response(get(build_conn(), picture.storage_path), 200) == "picture bytes"
  end

  test "a pending group cover belongs to the uploader until attached", %{
    owner: owner,
    group: group
  } do
    attrs = attrs("group_images", "pending")

    image =
      Communities.create_pending_group_image!(Map.put(attrs, :group_id, group.id), actor: owner)

    path = image.thumbnail_path

    assert response(get(build_conn(), path), 404) == ""
    assert response(get(login(build_conn(), generate(user())), path), 404) == ""
    assert response(get(login(build_conn(), owner), path), 200) == "picture bytes"
    Communities.assign_group_image_to_group!(image, group.id, actor: owner)
    assert response(get(build_conn(), path), 200) == "picture bytes"
  end

  test "profile pictures follow replacement, suspension and deletion", %{owner: owner} do
    old_picture =
      Accounts.create_profile_picture!(
        Map.put(attrs("profile_pictures", owner.id), :user_id, owner.id),
        actor: owner
      )

    assert response(get(build_conn(), old_picture.storage_path), 200) == "picture bytes"

    current =
      Accounts.replace_profile_picture!(
        Map.put(attrs("profile_pictures", owner.id), :user_id, owner.id),
        actor: owner
      )

    assert response(get(build_conn(), old_picture.thumbnail_path), 404) == ""

    admin = generate(user(role: :admin))
    suspended = Accounts.suspend_user!(owner, "Under review", actor: admin)
    assert response(get(build_conn(), current.thumbnail_path), 404) == ""
    assert response(get(login(build_conn(), admin), current.storage_path), 200) == "picture bytes"

    Ash.Seed.update!(suspended, %{deleted_at: DateTime.utc_now()})
    assert response(get(login(build_conn(), admin), current.storage_path), 404) == ""
  end

  defp attrs(kind, directory) do
    key = "/uploads/#{kind}/#{directory}/#{Ecto.UUID.generate()}"

    %{
      filename: "photo.jpg",
      content_type: "image/jpeg",
      size_bytes: 13,
      storage_path: key <> ".jpg",
      thumbnail_path: key <> "_thumb.jpg"
    }
  end
end
