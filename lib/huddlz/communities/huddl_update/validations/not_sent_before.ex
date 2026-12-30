defmodule Huddlz.Communities.HuddlUpdate.Validations.NotSentBefore do
  @moduledoc "What a page has sent stays sent, even once the update is removed."
  use Ash.Resource.Validation

  alias Huddlz.Communities.HuddlUpdate

  @impl true
  def validate(changeset, _opts, _context) do
    id = Ash.Changeset.get_argument(changeset, :submission)

    if id && HuddlUpdate.sent?(id),
      do: {:error, field: :id, message: "has already been sent"},
      else: :ok
  end
end
