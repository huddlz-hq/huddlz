defmodule Huddlz.Communities.Huddl.Changes.HoldSeriesInOrder do
  @moduledoc """
  The update checks whether the source belongs to a series of its group.
  A one-off takes the single-date update path. For a series edit,
  `RequireActiveGroup` first locks that group with `FOR NO KEY UPDATE`.
  Under that lock, reread the source's series and collect the source and
  every date in the same group with that template, including earlier dates.
  When the edit makes the huddlz members only, the memberships of their
  current attendees are locked by ID for key share before the huddlz, so no
  attendee can leave between the check and the release.
  `LockedHuddl.hold_in_order/1` locks the selected huddl rows by ascending
  ID with `FOR UPDATE`, the same order used when releasing spots.

  The update then writes the source, loads its group-scoped template, updates
  the schedule and reconciles later dates in that group. It then records the
  source and scheduled starts in `huddl_series_dates`. Run this change before
  any change that locks the source individually.
  """

  use Ash.Resource.Change

  alias Huddlz.Communities.{GroupMember, Huddl}
  alias Huddlz.Communities.Huddl.Changes.LockedHuddl

  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      cond do
        Ash.Changeset.get_argument(changeset, :edit_type) == "all" ->
          hold_series(changeset)

        Ash.Changeset.fetch_change(changeset, :is_private) == {:ok, true} ->
          hold_memberships(changeset.data.group_id, [changeset.data.id])

        true ->
          :ok
      end

      changeset
    end)
  end

  defp hold_series(%{data: %{id: id, group_id: group_id}} = changeset) do
    {series, private?} = current_series(id)

    dates =
      Huddl
      |> Ash.Query.for_read(:read_for_group_lifecycle)
      |> Ash.Query.filter(group_id == ^group_id and (id == ^id or huddl_template_id in ^series))

    # Even when the source is already private, a later date may still be public.
    # Reserve its attendees' memberships before holding *any* huddl in the series.
    if Map.get(changeset.attributes, :is_private, private?) do
      public_ids =
        dates
        |> Ash.Query.filter(not is_private)
        |> Ash.Query.select(:id)
        |> Ash.read!(authorize?: false)
        |> Enum.map(& &1.id)

      hold_memberships(group_id, public_ids)
    end

    LockedHuddl.hold_in_order(dates)
  end

  defp hold_memberships(_group_id, []), do: :ok

  defp hold_memberships(group_id, huddl_ids) do
    GroupMember
    |> Ash.Query.filter(group_id == ^group_id and exists(user.rsvps, huddl_id in ^huddl_ids))
    |> Ash.Query.select(:id)
    |> Ash.Query.sort(id: :asc)
    |> Ash.Query.lock("FOR KEY SHARE")
    |> Ash.read!(authorize?: false)
  end

  defp current_series(id) do
    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(id == ^id and in_series)
    |> Ash.Query.select([:huddl_template_id, :is_private])
    |> Ash.read_one!(authorize?: false)
    |> case do
      nil -> {[], false}
      huddl -> {[huddl.huddl_template_id], huddl.is_private}
    end
  end
end
