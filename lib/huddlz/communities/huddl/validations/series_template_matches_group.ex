defmodule Huddlz.Communities.Huddl.Validations.SeriesTemplateMatchesGroup do
  @moduledoc """
  Ensures an internally supplied `series_template_id` belongs to the huddl's own
  group so no action can link a huddl to another group's series.
  """
  use Ash.Resource.Validation

  require Ash.Query

  alias Huddlz.Communities.HuddlTemplate

  @impl true
  def validate(changeset, _opts, _context) do
    case Ash.Changeset.get_argument(changeset, :series_template_id) do
      nil ->
        :ok

      template_id ->
        group_id = Ash.Changeset.get_attribute(changeset, :group_id)

        exists? =
          not is_nil(group_id) and
            HuddlTemplate
            |> Ash.Query.filter(id == ^template_id and home_group_id == ^group_id)
            |> Ash.exists?(authorize?: false)

        if exists? do
          :ok
        else
          {:error, field: :series_template_id, message: "must belong to this huddl's group"}
        end
    end
  end
end
