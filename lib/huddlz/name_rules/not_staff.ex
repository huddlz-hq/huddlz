defmodule Huddlz.NameRules.NotStaff do
  @moduledoc "Refuses a name that reads as huddlz itself or as somebody who works for it."
  use Ash.Resource.Validation

  alias Ash.Error.Changes.InvalidAttribute

  @impl true
  def validate(changeset, opts, _context),
    do: check(Ash.Changeset.get_attribute(changeset, opts[:attribute]), opts[:attribute])

  # An atomic update holds the new name with its atomics once it has been cast.
  @impl true
  def atomic(changeset, opts, context) do
    case Keyword.fetch(changeset.atomics, opts[:attribute]) do
      {:ok, name} -> check(name, opts[:attribute])
      :error -> validate(changeset, opts, context)
    end
  end

  defp check(name, attribute) do
    if Huddlz.NameRules.looks_like_staff?(to_string(name)) do
      {:error,
       InvalidAttribute.exception(
         field: attribute,
         value: name,
         message: "Choose a name that doesn't look like it comes from huddlz or its staff."
       )}
    else
      :ok
    end
  end
end
