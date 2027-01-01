defmodule Huddlz.Communities.Group.Validations.NoUpcomingHuddlz do
  @moduledoc """
  Keeps a group open while it has upcoming huddlz, so that people going are
  told each one is cancelled before the group closes.
  """

  use Ash.Resource.Validation

  alias Huddlz.Communities.Huddl

  require Ash.Query

  @impl true
  def validate(changeset, opts, _context) do
    # Read without visibility filtering: draft and private records must not hide
    # a scheduled published huddl from the lifecycle invariant.
    Huddl
    |> Ash.Query.for_read(:archive_blockers, %{}, authorize?: false)
    |> Ash.Query.filter(group_id == ^changeset.data.id)
    |> Ash.Query.select([:title])
    |> Ash.read!()
    |> Enum.map(&to_string(&1.title))
    |> Enum.uniq()
    |> Enum.join(", ")
    |> case do
      "" ->
        :ok

      titles ->
        {:error, message: "Finish or cancel these huddlz before #{opts[:before]}: #{titles}"}
    end
  end
end
