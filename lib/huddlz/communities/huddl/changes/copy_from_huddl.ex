defmodule Huddlz.Communities.Huddl.Changes.CopyFromHuddl do
  @moduledoc """
  Fills a new huddl from the huddl named by `copied_from_id`, which the actor
  must be able to organize.

  Anything the caller leaves out comes from the source: its details, location,
  capacity, visibility, local start time and duration, and a copy of its cover.
  The date is always the caller's. RSVPs, photos, turnout, lifecycle and the
  series stay with the source; the copy shares nothing with it afterwards, and
  only its audit history records where it came from.

  Runs first in `:create` so the copied values feed the location, time zone
  and schedule changes that follow.
  """

  use Ash.Resource.Change

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.CopyDefaults
  alias Huddlz.Communities.Huddl.CoverCopy

  @impl true
  def change(changeset, _opts, context) do
    case Ash.Changeset.get_argument(changeset, :copied_from_id) do
      nil -> changeset
      source_id -> copy_from(changeset, source_id, context.actor)
    end
  end

  defp copy_from(changeset, source_id, actor) do
    case fetch_source(source_id, actor) do
      {:ok, source} ->
        changeset
        |> put_group(source)
        |> put_copied_attributes(source)
        |> require_location(source)
        |> put_schedule(source)
        |> copy_cover(source)
        |> record_source(source)

      :error ->
        Ash.Changeset.add_error(changeset,
          field: :copied_from_id,
          message: "could not be found"
        )
    end
  end

  # Only a confirmed owner or organizer of the source's active group can copy
  # it. One authorized query answers that and reads the source, field
  # policies included, so the values copied are the ones the actor could read
  # at the moment the copy was allowed. It runs before any of them reach the
  # changeset: a changeset is shown back to its caller (a form, an error)
  # whether or not the create is later authorized. Any other huddl counts as
  # missing.
  defp fetch_source(source_id, %{id: actor_id} = actor) when not is_nil(actor_id) do
    case Communities.get_copy_source(source_id, actor: actor) do
      {:ok, %Huddl{} = source} -> {:ok, source}
      _missing -> :error
    end
  end

  defp fetch_source(_source_id, _actor), do: :error

  @doc """
  The id of the huddl `changeset` copies, or nil when it copies none: no
  source was named, or the actor may not copy the one that was.
  """
  def source_id(%Ash.Changeset{context: context}),
    do: get_in(context, [:paper_trail_metadata, :copied_from_id])

  defp put_group(changeset, source) do
    if supplied?(changeset, :group_id) and
         Ash.Changeset.get_attribute(changeset, :group_id) != source.group_id do
      Ash.Changeset.add_error(changeset,
        field: :group_id,
        message: "must be the copied huddl's group"
      )
    else
      Ash.Changeset.change_attribute(changeset, :group_id, source.group_id)
    end
  end

  defp put_copied_attributes(changeset, source) do
    Enum.reduce(CopyDefaults.attributes(source), changeset, fn {attribute, value}, changeset ->
      if supplied?(changeset, attribute) do
        changeset
      else
        Ash.Changeset.change_attribute(changeset, attribute, value)
      end
    end)
  end

  # Attribute defaults count as changes on create; only the caller's own
  # values should win over the source's.
  defp supplied?(changeset, attribute) do
    Ash.Changeset.changing_attribute?(changeset, attribute) and
      attribute not in changeset.defaults
  end

  # A copy that meets in person needs a location. The resource's own check
  # skips copies so this is the only error: when the source's location was
  # deleted from the address book, it names that place so the caller knows
  # why the field is empty.
  defp require_location(changeset, source) do
    physical? = Ash.Changeset.get_attribute(changeset, :event_type) in [:in_person, :hybrid]

    if physical? and is_nil(Ash.Changeset.get_attribute(changeset, :group_location_id)) do
      Ash.Changeset.add_error(changeset,
        field: :group_location_id,
        message: missing_location_message(source)
      )
    else
      changeset
    end
  end

  defp missing_location_message(%{group_location_id: nil, event_type: event_type} = source)
       when event_type in [:in_person, :hybrid],
       do: "#{removed_location_name(source)} was removed from the address book; choose a location"

  defp missing_location_message(_source), do: "is required for in-person and hybrid huddlz"

  defp removed_location_name(%{physical_location: address})
       when is_binary(address) and address != "",
       do: address

  defp removed_location_name(_source), do: "The copied huddl's location"

  # A copy is scheduled either by date (start time and duration default to
  # the source's) or by a start timestamp (the end defaults to the source's
  # length). Either way the action's FutureStart validation requires it to
  # start in the future. One sent blank was cleared on purpose, so it is left
  # for `CalculateDateTimeFromInputs` to ask for.
  defp put_schedule(changeset, source) do
    if supplied?(changeset, :starts_at) do
      default_ends_at(changeset, source)
    else
      changeset
      |> require_date()
      |> default_argument(:start_time, fn -> CopyDefaults.local_start_time(source) end)
      |> default_argument(:duration_minutes, fn -> CopyDefaults.duration_minutes(source) end)
    end
  end

  defp default_ends_at(changeset, source) do
    starts_at = Ash.Changeset.get_attribute(changeset, :starts_at)

    if supplied?(changeset, :ends_at) or is_nil(starts_at) do
      changeset
    else
      ends_at = DateTime.add(starts_at, CopyDefaults.duration_minutes(source), :minute)
      Ash.Changeset.change_attribute(changeset, :ends_at, ends_at)
    end
  end

  defp require_date(changeset) do
    if Ash.Changeset.fetch_argument(changeset, :date) == :error do
      Ash.Changeset.add_error(changeset,
        field: :date,
        message: "is required when copying a huddl"
      )
    else
      changeset
    end
  end

  defp default_argument(changeset, argument, value) do
    if Ash.Changeset.fetch_argument(changeset, argument) == :error do
      Ash.Changeset.set_argument(changeset, argument, value.())
    else
      changeset
    end
  end

  defp copy_cover(changeset, source) do
    Ash.Changeset.after_action(changeset, &copy_cover_to(&1, &2, source))
  end

  # The form supplies its pending upload just before submission, after changes
  # have run. Decide here so that an uploaded replacement takes precedence.
  # The cover copied is the one the source's read named when the copy was
  # allowed, even if the source has a newer cover by now.
  defp copy_cover_to(changeset, huddl, source) do
    if Ash.Changeset.get_argument(changeset, :pending_image_id) ||
         Ash.Changeset.get_argument(changeset, :copy_cover) == false do
      {:ok, huddl}
    else
      case CoverCopy.copy(source.current_cover_image_id, huddl.id, cover_opts(changeset)) do
        :ok -> {:ok, huddl}
        {:error, error} -> {:error, error}
      end
    end
  end

  # The source is recorded on the huddl's own history, not its cover's.
  defp cover_opts(changeset) do
    changeset
    |> Huddlz.Audit.nested_opts()
    |> update_in(
      [:context, :paper_trail_metadata],
      &Map.drop(&1, [:copied_from_id, :copied_source_ends_at])
    )
  end

  defp record_source(changeset, source) do
    metadata =
      (changeset.context[:paper_trail_metadata] || %{})
      |> Map.put(:copied_from_id, source.id)
      |> Map.put(:copied_source_ends_at, source.ends_at)

    Ash.Changeset.put_context(changeset, :paper_trail_metadata, metadata)
  end
end
