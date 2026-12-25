defmodule Huddlz.Storage.HuddlPhotos do
  @moduledoc """
  Post-huddl gallery uploads. Grid thumbnails are square crops; the lightbox
  shows the original.
  """
  use Huddlz.Storage.Pictures, prefix: "huddl_photos", shape: :square
end
