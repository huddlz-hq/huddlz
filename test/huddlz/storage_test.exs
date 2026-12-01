defmodule Huddlz.StorageTest do
  use ExUnit.Case, async: true

  setup do
    Mox.stub_with(Huddlz.MockStorage, Huddlz.Storage.Local)
    :ok
  end

  alias Huddlz.MockStorage
  alias Huddlz.Storage
  alias Huddlz.Storage.Local

  test "concurrent callers keep their own storage URL stubs" do
    owner = self()
    path = "/uploads/cover.jpg"

    remote =
      Task.async(fn ->
        Mox.stub(MockStorage, :url, fn path -> "https://covers.storage.example.com" <> path end)
        send(owner, {:remote_storage_ready, self()})

        receive do
          :read_cover_url -> Storage.url(path)
        end
      end)

    assert_receive {:remote_storage_ready, remote_pid}, 1_000
    assert Storage.url(path) == path

    send(remote_pid, :read_cover_url)
    assert Task.await(remote) == "https://covers.storage.example.com/uploads/cover.jpg"
    assert Storage.url(path) == path
  end

  describe "Storage.Local" do
    setup do
      # Create a unique test directory
      test_id = :rand.uniform(999_999)

      on_exit(fn ->
        File.rm_rf!("priv/static/uploads/test_#{test_id}")
      end)

      {:ok, test_id: test_id}
    end

    test "put/3 stores a file and returns the path", %{test_id: test_id} do
      # Create a temp file with content
      temp_path = Path.join(System.tmp_dir!(), "test_file_#{test_id}.txt")
      File.write!(temp_path, "test content")

      on_exit(fn -> File.rm(temp_path) end)

      storage_path = "/uploads/test_#{test_id}/stored_file.txt"

      assert {:ok, ^storage_path} = Local.put(temp_path, storage_path, "text/plain")

      # Verify file exists in target location
      full_path = Path.join("priv/static", storage_path)
      assert File.exists?(full_path)
      assert File.read!(full_path) == "test content"
    end

    test "put/3 returns an error when the destination directory cannot be created", %{
      test_id: test_id
    } do
      temp_path = Path.join(System.tmp_dir!(), "test_file_#{test_id}.txt")
      File.write!(temp_path, "test content")
      on_exit(fn -> File.rm(temp_path) end)

      blocked_directory = "priv/static/uploads/test_#{test_id}"
      File.mkdir_p!(Path.dirname(blocked_directory))
      File.write!(blocked_directory, "not a directory")

      assert {:error, _reason} =
               Local.put(temp_path, "/uploads/test_#{test_id}/stored_file.txt", "text/plain")
    end

    test "delete/1 removes a file", %{test_id: test_id} do
      # Create a file to delete
      storage_path = "/uploads/test_#{test_id}/to_delete.txt"
      full_path = Path.join("priv/static", storage_path)
      File.mkdir_p!(Path.dirname(full_path))
      File.write!(full_path, "delete me")

      assert File.exists?(full_path)
      assert :ok = Local.delete(storage_path)
      refute File.exists?(full_path)
    end

    test "copy/3 duplicates a stored file at a new path", %{test_id: test_id} do
      source_path = "/uploads/test_#{test_id}/source.txt"
      destination_path = "/uploads/test_#{test_id}/destination.txt"
      source_full_path = Path.join("priv/static", source_path)

      File.mkdir_p!(Path.dirname(source_full_path))
      File.write!(source_full_path, "copy me")

      assert {:ok, ^destination_path} =
               Local.copy(source_path, destination_path, "text/plain")

      assert File.read!(Path.join("priv/static", destination_path)) == "copy me"
    end

    test "delete/1 returns ok for non-existent file", %{test_id: test_id} do
      storage_path = "/uploads/test_#{test_id}/nonexistent.txt"
      assert :ok = Local.delete(storage_path)
    end

    test "exists?/1 returns true for existing file", %{test_id: test_id} do
      storage_path = "/uploads/test_#{test_id}/exists.txt"
      full_path = Path.join("priv/static", storage_path)
      File.mkdir_p!(Path.dirname(full_path))
      File.write!(full_path, "I exist")

      assert Local.exists?(storage_path)
    end

    test "exists?/1 returns false for non-existent file", %{test_id: test_id} do
      storage_path = "/uploads/test_#{test_id}/not_exists.txt"
      refute Local.exists?(storage_path)
    end

    test "url/1 returns the storage path as-is" do
      storage_path = "/uploads/profile_pictures/user123/avatar.jpg"
      assert Local.url(storage_path) == storage_path
    end
  end

  describe "Storage.ProfilePictures" do
    alias Huddlz.Storage.ProfilePictures

    setup do
      test_id = :rand.uniform(999_999)
      user_id = "test-user-#{test_id}"

      on_exit(fn ->
        File.rm_rf!("priv/static/uploads/profile_pictures/#{user_id}")
      end)

      {:ok, test_id: test_id, user_id: user_id}
    end

    test "store/4 stores file from source path and returns storage metadata", %{
      test_id: test_id,
      user_id: user_id
    } do
      # Create a temp file simulating an upload
      temp_path = Path.join(System.tmp_dir!(), "upload_#{test_id}.png")
      # Write a minimal valid PNG (1x1 transparent pixel)
      png_content =
        Base.decode64!(
          "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
        )

      File.write!(temp_path, png_content)
      on_exit(fn -> File.rm(temp_path) end)

      # Call store with (source_path, original_filename, content_type, user_id)
      assert {:ok, metadata} =
               ProfilePictures.store(temp_path, "avatar.png", "image/png", user_id)

      # Verify the metadata structure
      assert %{storage_path: storage_path, thumbnail_path: thumbnail_path, size_bytes: size} =
               metadata

      assert storage_path =~ "/uploads/profile_pictures/#{user_id}/"
      assert storage_path =~ ~r/\.png$/
      assert thumbnail_path =~ "/uploads/profile_pictures/#{user_id}/"
      assert thumbnail_path =~ ~r/_thumb\.jpg$/

      # Verify the original file was stored
      full_path = Path.join("priv/static", storage_path)
      assert File.exists?(full_path)
      assert File.stat!(full_path).size == size
      assert Image.shape(Image.open!(full_path)) == {1, 1, 4}

      # Verify the thumbnail was stored
      thumb_full_path = Path.join("priv/static", thumbnail_path)
      assert File.exists?(thumb_full_path)
    end

    test "store/4 rejects invalid file extensions", %{test_id: test_id, user_id: user_id} do
      temp_path = Path.join(System.tmp_dir!(), "upload_#{test_id}.gif")
      File.write!(temp_path, "fake gif content")
      on_exit(fn -> File.rm(temp_path) end)

      assert {:error, :invalid_extension} =
               ProfilePictures.store(temp_path, "avatar.gif", "image/gif", user_id)
    end

    test "store/4 rejects a disallowed content type even with a valid extension", %{
      test_id: test_id,
      user_id: user_id
    } do
      temp_path = Path.join(System.tmp_dir!(), "upload_#{test_id}.png")
      File.write!(temp_path, "not really an image")
      on_exit(fn -> File.rm(temp_path) end)

      assert {:error, "Invalid file type. Allowed: JPG, PNG, WebP"} =
               ProfilePictures.store(temp_path, "avatar.png", "text/html", user_id)
    end

    test "store/4 rejects corrupt content with an image filename and content type", %{
      test_id: test_id,
      user_id: user_id
    } do
      temp_path = Path.join(System.tmp_dir!(), "upload_#{test_id}.jpg")
      File.write!(temp_path, "not really an image")
      on_exit(fn -> File.rm(temp_path) end)

      assert {:error, :invalid_image} =
               ProfilePictures.store(temp_path, "avatar.jpg", "image/jpeg", user_id)
    end

    test "store/4 rejects files that are too large", %{test_id: test_id, user_id: user_id} do
      temp_path = Path.join(System.tmp_dir!(), "upload_#{test_id}.png")
      # Create a file larger than 5MB
      large_content = :binary.copy(<<0>>, 6 * 1024 * 1024)
      File.write!(temp_path, large_content)
      on_exit(fn -> File.rm(temp_path) end)

      assert {:error, "File too large. Maximum size: 5MB"} =
               ProfilePictures.store(temp_path, "large.png", "image/png", user_id)
    end

    test "generate_path/2 generates correct path structure" do
      user_id = "user-123-456"
      filename = "my_avatar.jpg"

      path = ProfilePictures.generate_path(user_id, filename)

      assert path =~ "/uploads/profile_pictures/"
      assert path =~ user_id
      assert path =~ ~r/\.jpg$/
    end

    test "generate_path/2 preserves file extension" do
      user_id = "user-789"

      assert ProfilePictures.generate_path(user_id, "test.png") =~ ~r/\.png$/
      assert ProfilePictures.generate_path(user_id, "test.webp") =~ ~r/\.webp$/
      assert ProfilePictures.generate_path(user_id, "test.jpeg") =~ ~r/\.jpeg$/
    end

    test "url/1 delegates to storage adapter" do
      storage_path = "/uploads/profile_pictures/user123/avatar.jpg"
      # In test/dev, this uses local storage
      url = ProfilePictures.url(storage_path)

      # Local storage returns the path as-is
      assert url == storage_path
    end

    test "validate_file_type/1 allows valid image types" do
      assert ProfilePictures.validate_file_type("image/jpeg") == :ok
      assert ProfilePictures.validate_file_type("image/png") == :ok
      assert ProfilePictures.validate_file_type("image/webp") == :ok
    end

    test "validate_file_type/1 rejects invalid types" do
      assert {:error, _} = ProfilePictures.validate_file_type("text/plain")
      assert {:error, _} = ProfilePictures.validate_file_type("application/pdf")
      assert {:error, _} = ProfilePictures.validate_file_type("image/gif")
    end

    test "validate_file_size/1 allows files under 5MB" do
      # 5MB = 5 * 1024 * 1024 = 5,242,880 bytes
      assert ProfilePictures.validate_file_size(1_000) == :ok
      assert ProfilePictures.validate_file_size(5_242_879) == :ok
    end

    test "validate_file_size/1 rejects files over 5MB" do
      # 5MB = 5 * 1024 * 1024 = 5,242,880 bytes
      assert {:error, _} = ProfilePictures.validate_file_size(5_242_881)
      assert {:error, _} = ProfilePictures.validate_file_size(10_000_000)
    end
  end

  # The content-type allowlist runs before the file is read/decoded, so a
  # bogus content type is rejected regardless of the bytes on disk. These
  # cover that the allowlist is wired into every store entry point (it was
  # previously dead code, leaving the client-supplied content type trusted).
  describe "Storage.HuddlCoverImages content-type allowlist" do
    alias Huddlz.Storage.HuddlCoverImages

    setup do
      temp_path = Path.join(System.tmp_dir!(), "huddl_#{:rand.uniform(999_999)}.png")
      File.write!(temp_path, "not really an image")
      on_exit(fn -> File.rm(temp_path) end)
      {:ok, temp_path: temp_path}
    end

    test "store/4 rejects a disallowed content type", %{temp_path: temp_path} do
      assert {:error, "Invalid file type. Allowed: JPG, PNG, WebP"} =
               HuddlCoverImages.store(temp_path, "banner.png", "text/html", "huddl-1")
    end

    test "store_pending/3 rejects a disallowed content type", %{temp_path: temp_path} do
      assert {:error, "Invalid file type. Allowed: JPG, PNG, WebP"} =
               HuddlCoverImages.store_pending(temp_path, "banner.png", "application/pdf")
    end
  end

  describe "Storage.GroupImages content-type allowlist" do
    alias Huddlz.Storage.GroupImages

    setup do
      temp_path = Path.join(System.tmp_dir!(), "group_#{:rand.uniform(999_999)}.png")
      File.write!(temp_path, "not really an image")
      on_exit(fn -> File.rm(temp_path) end)
      {:ok, temp_path: temp_path}
    end

    test "store/4 rejects a disallowed content type", %{temp_path: temp_path} do
      assert {:error, "Invalid file type. Allowed: JPG, PNG, WebP"} =
               GroupImages.store(temp_path, "banner.png", "text/html", "group-1")
    end

    test "store_pending/3 rejects a disallowed content type", %{temp_path: temp_path} do
      assert {:error, "Invalid file type. Allowed: JPG, PNG, WebP"} =
               GroupImages.store_pending(temp_path, "banner.png", "application/pdf")
    end
  end
end
