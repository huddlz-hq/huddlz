defmodule Huddlz.Storage.GroupImages do
  @moduledoc "Group covers, stored as 16:9 banners for card layouts and hero sections."
  use Huddlz.Storage.Pictures,
    prefix: "group_images",
    shape: :banner,
    max_file_size: 5 * 1024 * 1024,
    too_large: "File too large. Maximum size: 5MB"
end
