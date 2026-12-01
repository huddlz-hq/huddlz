defmodule Huddlz.ImageProcessingTest do
  use ExUnit.Case, async: true

  alias Huddlz.ImageProcessing
  alias Vix.Vips.Image, as: VipsImage

  for type <- ["image/jpeg", "image/png"] do
    test "encoding animated WebP as #{type} stores only the first frame" do
      binary = File.read!("test/fixtures/animated_transparent.webp")
      {:ok, first_frame} = Image.from_binary(binary)
      assert {:ok, original, _thumbnail} = ImageProcessing.prepare(binary, unquote(type), :square)
      assert {:ok, image} = Image.from_binary(original)

      assert {Image.width(image), Image.height(image)} ==
               {Image.width(first_frame), Image.height(first_frame)}

      # The second frame paints this transparent area blue.
      [_, _, blue | _] = Image.get_pixel!(image, 12, 2)
      assert blue < 20
    end
  end

  test "nothing is made from half a picture" do
    whole = Image.open!("test/fixtures/test_image.jpg")

    for {extension, type} <- [
          {".jpg", "image/jpeg"},
          {".png", "image/png"},
          {".webp", "image/webp"}
        ] do
      complete = Image.write!(whole, :memory, suffix: extension)
      half = binary_part(complete, 0, div(byte_size(complete), 2))

      assert {:error, _} = ImageProcessing.prepare(half, type, :square)
      assert {:error, _} = ImageProcessing.prepare(half, type, :banner)
    end
  end

  test "an unsupported output type returns an error before decoding" do
    binary = File.read!("test/fixtures/test_image.jpg")
    assert {:error, :unsupported_type} = ImageProcessing.prepare(binary, "image/gif", :square)
    assert {:error, :unsupported_type} = ImageProcessing.prepare(<<>>, "image/gif", :square)
  end

  test "full-size WebP keeps both frames, timing, loop count and transparency" do
    binary = File.read!("test/fixtures/animated_transparent.webp")
    assert {:ok, original, _thumbnail} = ImageProcessing.prepare(binary, "image/webp", :square)
    assert {:ok, image} = Image.from_binary(original, pages: :all)
    assert Image.pages(image) == 2
    assert {:ok, [110, 230]} = VipsImage.header_value(image, "delay")
    assert {:ok, 3} = VipsImage.header_value(image, "loop")
    assert {:ok, [first, second]} = Image.extract_pages(image)
    assert [_, _, _, 0] = Image.get_pixel!(first, 12, 2)
    assert [_, _, blue, 255] = Image.get_pixel!(second, 12, 2)
    assert blue > 240
  end

  test "thumbnails are cropped to a 256 pixel square or a 1280x720 banner" do
    binary = File.read!("test/fixtures/tall_red_blue.png")
    {:ok, source} = Image.from_binary(binary)
    assert Image.height(source) > Image.width(source)

    assert {:ok, _original, square} = ImageProcessing.prepare(binary, "image/png", :square)
    assert {256, 256, 3} = Image.shape(Image.from_binary!(square))

    assert {:ok, _original, banner} = ImageProcessing.prepare(binary, "image/png", :banner)
    assert {1280, 720, 3} = Image.shape(Image.from_binary!(banner))
  end

  test "data that is not a picture is refused" do
    assert {:error, _} = ImageProcessing.prepare("not an image", "image/jpeg", :square)
  end
end
