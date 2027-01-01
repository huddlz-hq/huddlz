defmodule HuddlPhotosSteps do
  use Cucumber.StepDefinition
  import ExUnit.Assertions
  import Huddlz.Generator
  @endpoint HuddlzWeb.Endpoint
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Huddlz.Test.Helpers.Authentication
  alias Huddlz.Communities
  alias Huddlz.Storage.HuddlPhotos

  step "I attend a finished private huddl with a shared photograph", context do
    owner = generate(user())
    member = generate(user())

    {group, [membership]} =
      generate_group_with_members(
        owner: owner,
        group: [is_public: false],
        members: [%{user: member, role: :member}]
      )

    huddl = generate(past_huddl(group_id: group.id, creator_id: owner.id, is_private: true))
    attended!(huddl, member)

    {:ok, attrs} =
      HuddlPhotos.store("test/fixtures/test_image.jpg", "friends.jpg", "image/jpeg", huddl.id)

    photo =
      Communities.create_huddl_photo!(
        Map.merge(attrs, %{
          filename: "friends.jpg",
          content_type: "image/jpeg",
          huddl_id: huddl.id
        }),
        actor: owner
      )

    ExUnit.Callbacks.on_exit(fn ->
      File.rm_rf!("priv/static/uploads/huddl_photos/#{huddl.id}")
    end)

    Map.merge(context, %{
      member: member,
      owner: owner,
      photo: photo,
      membership: membership,
      links: [HuddlPhotos.url(photo.storage_path), HuddlPhotos.url(photo.thumbnail_path)]
    })
  end

  step "I open the photograph and its small preview", context do
    Map.put(
      context,
      :images,
      Enum.map(context.links, &get(login(build_conn(), context.member), &1))
    )
  end

  step "I receive both images for my private use", context do
    for image <- context.images do
      assert <<255, 216, _::binary>> = response(image, 200)
      assert ["private, no-store"] == Plug.Conn.get_resp_header(image, "cache-control")
    end

    context
  end

  step "the owner removes me from the group", context do
    Communities.remove_member!(context.membership, context.membership.group_id, context.member.id,
      actor: context.owner
    )

    context
  end

  step "my saved photograph links are unavailable", context do
    assert_unavailable(context.links, context.member)
    context
  end

  step "visitors outside the group cannot open the photograph", context do
    assert_unavailable(context.links, generate(user()))
    assert_unavailable(context.links, nil)
    context
  end

  step "the owner removes the photograph", context do
    Communities.destroy_huddl_photo!(context.photo, actor: context.owner)
    context
  end

  step "the owner's saved photograph links are unavailable", context do
    assert_unavailable(context.links, context.owner)
    context
  end

  defp assert_unavailable(links, user) do
    for path <- links do
      conn = if user, do: login(build_conn(), user), else: build_conn()
      assert response(get(conn, path), 404) == ""
    end
  end

  step "a completed huddl with two shared photos", context do
    owner = generate(user(display_name: "Sam Rivera"))
    group = generate(group(owner_id: owner.id, actor: owner))
    huddl = generate(past_huddl(group_id: group.id, creator_id: owner.id))

    photos =
      for name <- ["friends.jpg", "sunset.jpg"] do
        {:ok, metadata} =
          HuddlPhotos.store(
            "test/fixtures/test_image.jpg",
            name,
            "image/jpeg",
            huddl.id
          )

        Communities.create_huddl_photo!(
          Map.merge(metadata, %{filename: name, content_type: "image/jpeg", huddl_id: huddl.id}),
          actor: owner
        )
      end

    ExUnit.Callbacks.on_exit(fn ->
      File.rm_rf!("priv/static/uploads/huddl_photos/#{huddl.id}")
    end)

    Map.merge(context, %{
      owner: owner,
      huddl: huddl,
      photos: photos,
      gallery_path: "/groups/#{group.slug}/huddlz/#{huddl.id}"
    })
  end

  step "I organized a public huddl that has since ended", context do
    owner = generate(user())
    me = generate(user())

    {group, [membership]} =
      generate_group_with_members(
        owner: owner,
        group: [is_public: true],
        members: [%{user: me, role: :organizer}]
      )

    huddl = generate(past_huddl(group_id: group.id, creator_id: me.id))

    Map.merge(context, %{
      me: me,
      created_owner: owner,
      created_group: group,
      my_membership: membership,
      huddl: huddl,
      gallery_path: "/groups/#{group.slug}/huddlz/#{huddl.id}"
    })
  end

  step "an attendee shared a photo", context do
    attendee = generate(user())
    attended!(context.huddl, attendee)

    Communities.create_huddl_photo!(
      %{
        filename: "friends.jpg",
        content_type: "image/jpeg",
        size_bytes: 1000,
        storage_path: "/uploads/huddl_photos/#{context.huddl.id}/friends.jpg",
        huddl_id: context.huddl.id
      },
      actor: attendee
    )

    context
  end

  step "I have since left the gallery's group", context do
    Communities.leave_group!(context.my_membership, actor: context.me)
    context
  end

  step "I open the completed huddl", context do
    {:ok, gallery, _} = context.conn |> login(context.me) |> live(context.gallery_path)
    Map.put(context, :gallery, gallery)
  end

  step "I held a confirmed RSVP for that huddl", context do
    attended!(context.huddl, context.me)
    context
  end

  step "I can share photos but cannot remove the attendee's photo", context do
    assert has_element?(context.gallery, "button", "Browse photos")
    assert has_element?(context.gallery, "[aria-label='View photo']")
    refute has_element?(context.gallery, "[aria-label='Delete photo']")
    context
  end

  step "the owner opens the completed huddl", context do
    {:ok, gallery, _} = context.conn |> login(context.created_owner) |> live(context.gallery_path)
    Map.put(context, :gallery, gallery)
  end

  step "the other organizer opens the completed huddl", context do
    organizer = generate(user())

    generate(
      group_member(
        group_id: context.created_group.id,
        user_id: organizer.id,
        role: :organizer,
        actor: context.created_owner
      )
    )

    {:ok, gallery, _} = context.conn |> login(organizer) |> live(context.gallery_path)
    Map.put(context, :gallery, gallery)
  end

  step "they can share photos and remove the attendee's photo", context do
    assert has_element?(context.gallery, "button", "Browse photos")
    context.gallery |> element("[aria-label='Delete photo']") |> render_click()
    context.gallery |> element("button", "Delete photo") |> render_click()
    assert render(context.gallery) =~ "No photos yet"
    context
  end

  step "the creator opens the gallery with an unconfirmed address", context do
    creator = Ash.Seed.update!(context.owner, %{confirmed_at: nil})
    {:ok, gallery, _} = context.conn |> login(creator) |> live(context.gallery_path)
    Map.put(context, :gallery, gallery)
  end

  step "the creator can view the shared photos", context do
    assert has_element?(context.gallery, "button[aria-label='View photo']")
    context
  end

  step "the gallery offers no way to upload or delete photos", context do
    refute has_element?(context.gallery, "button", "Browse photos")
    refute has_element?(context.gallery, "button[aria-label='Delete photo']")
    context
  end

  step "I open its gallery in two tabs and remove a photo in one", context do
    {:ok, first, _} = context.conn |> login(context.owner) |> live(context.gallery_path)
    {:ok, second, _} = context.conn |> login(context.owner) |> live(context.gallery_path)
    photo = hd(context.photos)
    first |> element("button[phx-value-url='#{photo.storage_path}']") |> render_click()
    second |> element("button[phx-value-id='#{photo.id}']") |> render_click()
    second |> element("#confirm-delete-photo") |> render_click()
    refute has_element?(second, "button[phx-value-url='#{photo.storage_path}']")
    Map.merge(context, %{first_gallery: first, removed: photo})
  end

  step "the other gallery no longer offers the removed photo", context do
    refute has_element?(
             context.first_gallery,
             "button[phx-value-url='#{context.removed.storage_path}']"
           )

    refute has_element?(context.first_gallery, "#photo-lightbox")
    assert has_element?(context.first_gallery, ".photo-tile")
    context
  end

  step "one photo cannot currently be removed from storage", context do
    photo = hd(context.photos)
    path = Path.join("priv/static", photo.storage_path)
    File.rm!(path)
    File.mkdir_p!(path)
    Map.put(context, :blocked_photo, photo)
  end

  step "I try to remove that photo", context do
    {:ok, view, _} = context.conn |> login(context.owner) |> live(context.gallery_path)
    view |> element("button[phx-value-id='#{context.blocked_photo.id}']") |> render_click()
    view |> element("#confirm-delete-photo") |> render_click()
    Map.put(context, :gallery, view)
  end

  step "I see that deletion failed and can still view the gallery", context do
    assert has_element?(
             context.gallery,
             "#flash-error",
             "We couldn't delete that photo. Please try again."
           )

    assert has_element?(
             context.gallery,
             "button[phx-value-url='#{context.blocked_photo.storage_path}']"
           )

    context
  end
end
