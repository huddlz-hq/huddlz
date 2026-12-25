defmodule Huddlz.Storage.ProfilePictures do
  @moduledoc "Profile pictures, with square thumbnails."
  use Huddlz.Storage.Pictures,
    prefix: "profile_pictures",
    shape: :square,
    max_file_size: 5 * 1024 * 1024,
    too_large: "File too large. Maximum size: 5MB"
end
