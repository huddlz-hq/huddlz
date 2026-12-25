defmodule Huddlz.Communities.Huddl.Changes.Rsvp do
  @moduledoc """
  Handles RSVP logic: creates an attendee record if one doesn't already exist.
  The rsvp_count is computed as an aggregate, so no manual counter management is needed.

  Concurrency: locks the huddl row inside the action's transaction so that
  concurrent RSVPs serialize on capacity checks and cannot overbook.
  """
  use Ash.Resource.Change

  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.Changes.LockedHuddl
  alias Huddlz.Communities.Huddl.Changes.SpotLocks
  alias Huddlz.Communities.HuddlAttendee

  def change(changeset, _opts, %{actor: %{id: user_id}}) when not is_nil(user_id) do
    changeset
    |> Ash.Changeset.before_action(&SpotLocks.account(&1, user_id), prepend?: true)
    |> Ash.Changeset.before_action(&reserve_spot(&1, user_id))
  end

  def change(changeset, _opts, _context) do
    Ash.Changeset.add_error(changeset, "An actor is required to RSVP")
  end

  defp reserve_spot(cs, user_id) do
    case SpotLocks.huddl(cs.data.id, user_id, :at_capacity) do
      {:ok, %Huddl{} = huddl} ->
        reserve_spot(cs, huddl, user_id)

      error ->
        LockedHuddl.add_read_error(cs, error)
    end
  end

  defp reserve_spot(cs, huddl, user_id) do
    case fetch_existing_rsvp(huddl.id, user_id) do
      {:ok, nil} -> claim_or_reject(cs, huddl, user_id)
      {:ok, _attendee} -> cs
      {:error, error} -> Ash.Changeset.add_error(cs, error)
    end
  end

  defp claim_or_reject(cs, huddl, user_id) do
    if huddl.at_capacity do
      Ash.Changeset.add_error(cs, "This huddl is full")
    else
      create_rsvp!(cs, huddl.id, user_id)
      # Load-bearing: NotifyOrganizers and NotifyRsvpConfirmation skip when this flag is absent
      # so duplicate RSVPs do not enqueue spurious emails.
      Ash.Changeset.put_context(cs, :rsvp_created, true)
    end
  end

  defp fetch_existing_rsvp(huddl_id, user_id) do
    HuddlAttendee
    |> Ash.Query.for_read(:check_rsvp, %{huddl_id: huddl_id}, actor: %{id: user_id})
    |> Ash.read_one(authorize?: false)
  end

  defp create_rsvp!(cs, huddl_id, user_id) do
    HuddlAttendee
    |> Ash.Changeset.for_create(
      :rsvp,
      %{huddl_id: huddl_id, user_id: user_id},
      Huddlz.Audit.nested_opts(cs)
    )
    |> Ash.create!(authorize?: false)
  end
end
