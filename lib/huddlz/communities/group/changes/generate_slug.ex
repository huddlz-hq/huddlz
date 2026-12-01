defmodule Huddlz.Communities.Group.Changes.GenerateSlug do
  @moduledoc """
  Sets the group's slug on create, preferring a caller-supplied slug
  argument over an auto-derived one.

  Order of resolution:
    1. If the caller passed a `slug` argument and it's non-blank, use it.
       The group's slug validations judge it.
    2. Otherwise, derive it from the name. A derived slug always passes
       those validations: `Slug.slugify/1` joins transliterated words with
       single hyphens, and what it can still get wrong is put right here:
       control characters it lets through become word breaks and an
       overlong slug is cut to the longest one allowed.
    3. If the name has nothing a slug can be made of (only emoji or
       punctuation, say), the name is refused.
    4. If neither slug nor a valid name is available, leave the changeset
       alone — name validation will surface the real error.

  Only runs on create actions; update flows must not silently rewrite
  slugs.
  """
  use Ash.Resource.Change

  alias Huddlz.Communities.Group

  @impl true
  def change(%{action_type: :create} = changeset, _opts, _context) do
    case Ash.Changeset.get_argument(changeset, :slug) do
      slug when is_binary(slug) and slug != "" ->
        Ash.Changeset.force_change_attribute(changeset, :slug, slug)

      _ ->
        derive_from_name(changeset, Ash.Changeset.get_attribute(changeset, :name))
    end
  end

  def change(changeset, _opts, _context), do: changeset

  defp derive_from_name(changeset, nil), do: changeset

  defp derive_from_name(changeset, name) do
    if Group.valid_name_length?(name) do
      case slugify(to_string(name)) do
        "" ->
          Ash.Changeset.add_error(changeset,
            field: :name,
            message: "Must include a letter or number"
          )

        slug ->
          Ash.Changeset.force_change_attribute(changeset, :slug, slug)
      end
    else
      changeset
    end
  end

  defp slugify(name) do
    (Slug.slugify(name) || "")
    |> String.replace(~r/[^a-z0-9]+/, "-")
    |> String.slice(0, Group.slug_max_length())
    |> String.trim("-")
    |> clear_of_reserved()
  end

  # /groups/new is the page that creates a group, so a group named "New"
  # takes the next best address.
  defp clear_of_reserved("new"), do: "new-group"
  defp clear_of_reserved(slug), do: slug
end
