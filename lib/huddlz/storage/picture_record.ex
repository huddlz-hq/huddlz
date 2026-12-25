defmodule Huddlz.Storage.PictureRecord do
  @moduledoc """
  What every resource backed by stored picture files has in common: the file's
  details, where it is stored, and a history that leaves the paths out.
  """
  use Spark.Dsl.Fragment, of: Ash.Resource, extensions: [AshPaperTrail.Resource]

  paper_trail do
    ignore_attributes [:inserted_at, :updated_at, :filename, :storage_path, :thumbnail_path]
  end

  attributes do
    uuid_primary_key :id

    attribute :filename, :string do
      allow_nil? false
      public? true
      description "Original filename of the uploaded image"
    end

    attribute :content_type, :string do
      allow_nil? false
      public? true
      description "MIME type of the image (e.g., image/jpeg, image/png)"
    end

    attribute :size_bytes, :integer do
      allow_nil? false
      public? true
      description "File size in bytes"
    end

    attribute :storage_path, :string do
      allow_nil? false
      public? true
      description "Path to the original file in the storage system (S3, local, etc.)"
    end

    create_timestamp :inserted_at
  end

  identities do
    identity :unique_storage_path, [:storage_path]
  end
end
