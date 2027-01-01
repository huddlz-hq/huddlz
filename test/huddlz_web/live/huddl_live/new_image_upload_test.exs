defmodule HuddlzWeb.HuddlLive.NewImageUploadTest do
  @moduledoc """
  Tests for huddl image upload functionality in HuddlLive.New.
  """
  use HuddlzWeb.ConnCase, async: true

  import Huddlz.Generator
  import Huddlz.Test.Helpers.LocationSelection
  import Phoenix.LiveViewTest

  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.HuddlCoverImage
  alias Vix.Vips.Operation

  require Ash.Query

  @test_image_path "test/fixtures/test_image.jpg"

  describe "HuddlLive.New - image upload" do
    setup do
      owner = generate(user(role: :user))
      group = generate(group(is_public: true, owner_id: owner.id, actor: owner))
      %{owner: owner, group: group}
    end

    test "shows image upload area", %{conn: conn, owner: owner, group: group} do
      {:ok, view, _html} =
        conn
        |> login(owner)
        |> live(~p"/groups/#{group.slug}/huddlz/new")

      assert has_element?(view, "h2", "Cover image")
      assert has_element?(view, "*", "Drop a 16:9 image")
      assert has_element?(view, "*", "JPG, PNG, WebP")
    end

    test "creates huddl without image", %{conn: conn, owner: owner, group: group} do
      tomorrow = Date.utc_today() |> Date.add(1)

      {:ok, view, _html} =
        conn
        |> login(owner)
        |> live(~p"/groups/#{group.slug}/huddlz/new")

      # Set physical location through autocomplete component
      select_physical_location(view, group, owner, "Test Location")

      view
      |> form("#huddl-form", %{
        "form" => %{
          "title" => "No Image Huddl",
          "description" => "A huddl without an image",
          "date" => Date.to_iso8601(tomorrow),
          "start_time" => "14:00",
          "duration_minutes" => "60",
          "event_type" => "in_person"
        }
      })
      |> render_submit()

      # Should redirect to the new huddl's page
      {path, _flash} = assert_redirect(view)
      assert path =~ "/groups/#{group.slug}/huddlz/"

      # Verify huddl was created without image
      huddl =
        Huddl
        |> Ash.Query.filter(title: "No Image Huddl")
        |> Ash.read_one!(authorize?: false)
        |> Ash.load!(:current_image_url, authorize?: false)

      assert huddl.current_image_url == nil
    end

    test "eager upload creates pending image immediately", %{
      conn: conn,
      owner: owner,
      group: group
    } do
      {:ok, view, _html} =
        conn
        |> login(owner)
        |> live(~p"/groups/#{group.slug}/huddlz/new")

      # Upload a file - this is the critical test that should fail with the bug
      file_input(view, "#huddl-form", :huddl_cover_image, [
        %{
          name: "test_banner.jpg",
          content: File.read!(@test_image_path),
          type: "image/jpeg"
        }
      ])
      |> render_upload("test_banner.jpg")
      |> then(fn _ -> render_async(view, 5_000) end)

      # Should show "Image uploaded" confirmation
      html = render(view)
      assert html =~ "Image uploaded"
      refute has_element?(view, ".cover-upload[data-state=idle]")

      # Should have created a pending image record
      pending_count =
        HuddlCoverImage
        |> Ash.Query.filter(is_nil(huddl_id) and is_nil(deleted_at))
        |> Ash.count!(authorize?: false)

      assert pending_count >= 1
    end

    test "a cover that cannot be written within the size limit is refused in the slot", %{
      conn: conn,
      owner: owner,
      group: group
    } do
      # Noise as large as a stored picture may be. Written as PNG, which is lossless
      # and has no lower quality to fall back to, it is far over the limit.
      bands =
        for _band <- 1..3 do
          {:ok, noise} = Operation.gaussnoise(2560, 2560, sigma: 70.0, mean: 128.0)
          {:ok, bytes} = Operation.cast(noise, :VIPS_FORMAT_UCHAR)
          bytes
        end

      picture = Image.write!(Image.join_bands!(bands), :memory, suffix: ".jpg", quality: 60)
      assert byte_size(picture) < 5_000_000

      {:ok, view, _html} =
        conn
        |> login(owner)
        |> live(~p"/groups/#{group.slug}/huddlz/new")

      file_input(view, "#huddl-form", :huddl_cover_image, [
        %{name: "outgrows.png", content: picture, type: "image/png"}
      ])
      |> render_upload("outgrows.png")
      |> then(fn _ -> render_async(view, 30_000) end)

      assert has_element?(view, ".cover-slot-error", "Image must be 5 MB or smaller.")

      assert HuddlCoverImage
             |> Ash.Query.filter(is_nil(huddl_id) and uploaded_by_id == ^owner.id)
             |> Ash.count!(authorize?: false) == 0
    end

    test "form submit assigns pending image to new huddl", %{
      conn: conn,
      owner: owner,
      group: group
    } do
      tomorrow = Date.utc_today() |> Date.add(1)

      {:ok, view, _html} =
        conn
        |> login(owner)
        |> live(~p"/groups/#{group.slug}/huddlz/new")

      # Upload a file first
      file_input(view, "#huddl-form", :huddl_cover_image, [
        %{
          name: "banner.jpg",
          content: File.read!(@test_image_path),
          type: "image/jpeg"
        }
      ])
      |> render_upload("banner.jpg")
      |> then(fn _ -> render_async(view, 5_000) end)

      # Should show uploaded confirmation
      assert render(view) =~ "Image uploaded"

      # Set physical location through autocomplete component
      select_physical_location(view, group, owner, "Test Location")

      # Submit form with required fields
      view
      |> form("#huddl-form", %{
        "form" => %{
          "title" => "Image Upload Huddl",
          "description" => "A huddl with an image",
          "date" => Date.to_iso8601(tomorrow),
          "start_time" => "14:00",
          "duration_minutes" => "60",
          "event_type" => "in_person"
        }
      })
      |> render_submit()

      # Should redirect to the new huddl's page
      {path, _flash} = assert_redirect(view)
      assert path =~ "/groups/#{group.slug}/huddlz/"

      # Verify huddl has image
      huddl =
        Huddl
        |> Ash.Query.filter(title: "Image Upload Huddl")
        |> Ash.read_one!(authorize?: false)
        |> Ash.load!(:current_image_url, authorize?: false)

      assert huddl.current_image_url != nil
    end

    test "cancel pending image removes preview", %{conn: conn, owner: owner, group: group} do
      {:ok, view, _html} =
        conn
        |> login(owner)
        |> live(~p"/groups/#{group.slug}/huddlz/new")

      # Upload a file
      file_input(view, "#huddl-form", :huddl_cover_image, [
        %{
          name: "to_cancel.jpg",
          content: File.read!(@test_image_path),
          type: "image/jpeg"
        }
      ])
      |> render_upload("to_cancel.jpg")
      |> then(fn _ -> render_async(view, 5_000) end)

      # Should show uploaded
      assert render(view) =~ "Image uploaded"

      # Cancel the pending image
      view |> element("button[phx-click='cancel_pending_image']") |> render_click()

      # Should no longer show uploaded
      refute render(view) =~ "Image uploaded"
    end
  end

  # Helper to simulate selecting a physical location via SavedLocationPicker
  defp select_physical_location(view, group, owner, text) do
    location =
      generate(
        group_location(
          name: text,
          address: text,
          group_id: group.id,
          actor: owner
        )
      )

    select_saved_location(view, location)
  end
end
