defmodule Huddlz.Communities.Huddl.Changes.SuggestJoining do
  @moduledoc """
  Stamps `join_suggestions_sent_at` and raises `:group_join_suggestion` for
  each drop-in who held an RSVP when the huddl ended (ADR-0011).

  Invoked by the AshOban-scheduled `:suggest_joining` action about a day
  after the huddl ends. Eligibility is checked before enqueueing and again by
  the notification orchestrator on delivery: the person must still be a
  drop-in at the group, which the `:dropped_in` relationship answers
  (public group, not joined, no
  "Not now", never left or removed). The waitlist never counts, because
  only RSVPs are read.

  "Once per group" is kept by `DropInReminder.:mark_emailed`, an upsert
  that wins only for a row never emailed before. Whoever loses that race,
  or was emailed after an earlier huddl, is skipped.
  A claim whose suggestion turns out not to be raised, because the person
  can no longer open the huddl, is released again.
  Enqueue failures roll back the claim and huddl stamp so a later run can retry.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Notifications
  alias Huddlz.Notifications.HuddlAccess

  @impl true
  def change(changeset, _opts, _context) do
    changeset
    |> Ash.Changeset.force_change_attribute(:join_suggestions_sent_at, DateTime.utc_now())
    |> Ash.Changeset.after_action(fn _cs, huddl -> fan_out(huddl) end)
  end

  defp fan_out(huddl) do
    huddl = Ash.load!(huddl, [:group], authorize?: false)

    huddl.id
    |> Communities.list_huddl_attendees!(authorize?: false)
    |> Enum.map(& &1.user_id)
    |> people()
    |> Enum.filter(&suggestible?(&1, huddl))
    |> Enum.reduce_while({:ok, huddl}, fn user, result ->
      case suggest(user, huddl) do
        {:ok, _job} -> {:cont, result}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  # Settled before the claim: the suggestion names this huddl, so it is not
  # raised for someone who can no longer open it, and their one suggestion
  # stays free for a later huddl they can.
  defp suggestible?(user, huddl) do
    Communities.drop_in?(huddl.group_id, actor: user) and
      HuddlAccess.readable?(payload(huddl), user)
  end

  defp people([]), do: []

  defp people(user_ids) do
    User
    |> Ash.Query.filter(id in ^user_ids and is_nil(suspended_at))
    |> Ash.read!(authorize?: false)
  end

  defp suggest(user, huddl) do
    case Communities.mark_join_suggestion_emailed(
           %{group_id: huddl.group_id, user_id: user.id},
           authorize?: false
         ) do
      {:ok, reminder} ->
        user
        |> Notifications.deliver(:group_join_suggestion, payload(huddl))
        |> keep_or_release(reminder, user, huddl)

      {:error, %Ash.Error.Invalid{errors: [%Ash.Error.Changes.StaleRecord{}]}} ->
        {:ok, :already_suggested}

      {:error, reason} ->
        {:error, reason}
    end
  end

  # Access can close between the check in `suggestible?/2` and the claim. The
  # delivery then raises nothing, so the claim is handed back and a later
  # huddl the person can open still produces their suggestion. A delivery
  # skipped for any other reason keeps the claim, as it always has.
  defp keep_or_release({:ok, :skipped} = skipped, reminder, user, huddl) do
    if HuddlAccess.readable?(payload(huddl), user) do
      skipped
    else
      with {:ok, _reminder} <- Communities.release_join_suggestion(reminder, authorize?: false),
           do: skipped
    end
  end

  defp keep_or_release(result, _reminder, _user, _huddl), do: result

  defp payload(huddl) do
    %{
      "huddl_id" => huddl.id,
      "huddl_title" => to_string(huddl.title),
      "group_id" => huddl.group_id,
      "group_name" => to_string(huddl.group.name),
      "group_slug" => to_string(huddl.group.slug),
      "starts_at_iso" => DateTime.to_iso8601(huddl.starts_at),
      "time_zone" => huddl.time_zone
    }
  end
end
