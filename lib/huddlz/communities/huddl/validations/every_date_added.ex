defmodule Huddlz.Communities.Huddl.Validations.EveryDateAdded do
  @moduledoc """
  Holds back publishing while the dates of a new series are being added in the
  background. They copy the huddl that started it, so publishing that one alone
  would publish them as well, and publishing them all would leave some behind.
  """

  use Ash.Resource.Validation

  alias Huddlz.Communities.Workers.RegenerateRecurringSeries

  @impl true
  def validate(changeset, _opts, _context) do
    huddl = Ash.load!(changeset.data, :in_series, authorize?: false)

    if huddl.in_series and RegenerateRecurringSeries.pending?(huddl.huddl_template_id),
      do:
        {:error,
         message: "The dates of this series are still being added. Try again in a moment."},
      else: :ok
  end
end
