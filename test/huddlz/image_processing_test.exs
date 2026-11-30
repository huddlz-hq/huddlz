defmodule Huddlz.ImageProcessingTest do
  use ExUnit.Case, async: true

  alias Huddlz.ImageProcessing
  alias Vix.Vips.Image, as: VipsImage

  for type <- ["image/jpeg", "image/png"] do
    test "encoding animated WebP as #{type} stores only the first frame" do
      binary = File.read!("test/fixtures/animated_transparent.webp")
      {:ok, first_frame} = Image.from_binary(binary)
      assert {:ok, original} = ImageProcessing.create_original(binary, unquote(type))
      assert {:ok, image} = Image.from_binary(original)

      assert {Image.width(image), Image.height(image)} ==
               {Image.width(first_frame), Image.height(first_frame)}

      # The second frame paints this transparent area blue.
      [_, _, blue | _] = Image.get_pixel!(image, 12, 2)
      assert blue < 20
    end
  end

  test "neither the full-size picture nor a thumbnail is made from half a picture" do
    whole = Image.open!("test/fixtures/test_image.jpg")

    for {extension, type} <- [
          {".jpg", "image/jpeg"},
          {".png", "image/png"},
          {".webp", "image/webp"}
        ] do
      complete = Image.write!(whole, :memory, suffix: extension)
      half = binary_part(complete, 0, div(byte_size(complete), 2))

      assert {:error, _} = ImageProcessing.create_original(half, type)
      assert {:error, _} = ImageProcessing.create_thumbnail(half)
      assert {:error, _} = ImageProcessing.create_banner_thumbnail(half)
    end
  end

  test "an unsupported output type returns an error before decoding" do
    binary = File.read!("test/fixtures/test_image.jpg")
    assert {:error, :unsupported_type} = ImageProcessing.create_original(binary, "image/gif")
    assert {:error, :unsupported_type} = ImageProcessing.create_original(<<>>, "image/gif")
  end

  test "full-size WebP keeps both frames, timing, loop count and transparency" do
    binary = File.read!("test/fixtures/animated_transparent.webp")
    assert {:ok, original} = ImageProcessing.create_original(binary, "image/webp")
    assert {:ok, image} = Image.from_binary(original, pages: :all)
    assert Image.pages(image) == 2
    assert {:ok, [110, 230]} = VipsImage.header_value(image, "delay")
    assert {:ok, 3} = VipsImage.header_value(image, "loop")
    assert {:ok, [first, second]} = Image.extract_pages(image)
    assert [_, _, _, 0] = Image.get_pixel!(first, 12, 2)
    assert [_, _, blue, 255] = Image.get_pixel!(second, 12, 2)
    assert blue > 240
  end

  describe "create_thumbnail/1" do
    test "creates a 256px thumbnail from image binary" do
      {:ok, binary} = File.read("test/fixtures/test_image.jpg")

      assert {:ok, thumbnail} = ImageProcessing.create_thumbnail(binary)
      assert is_binary(thumbnail)

      # Verify it's smaller than original
      assert byte_size(thumbnail) < byte_size(binary)

      # Verify dimensions using Image library
      {:ok, image} = Image.from_binary(thumbnail)
      {width, height, _bands} = Image.shape(image)
      assert max(width, height) == 256
    end

    test "returns error for invalid image data" do
      assert {:error, _} = ImageProcessing.create_thumbnail("not an image")
    end
  end
end
