defmodule Huddlz.Communities.Huddl.Changes.SendReminders do
  @moduledoc """
  Tells people about a huddl ahead of time, at the times each of them chose:
  the people going that it's near, and members of the group who haven't answered
  that it's coming up. The waitlist hears neither.

  Invoked by the AshOban-scheduled `:send_reminders`, which finds huddlz where
  someone's time has come. What came due since `reminded_at` goes out, and
  `reminded_at` moves up. A time that passed more than an hour ago is skipped.
  """

  use Ash.Resource.Change

  require Ash.Query

  alias Huddlz.Communities.Huddl.Changes.RecipientHelpers
  alias Huddlz.Communities.HuddlAttendee
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Payload
  alias Huddlz.Notifications.Triggers

  @impl true
  def change(changeset, _opts, _context) do
    now = DateTime.utc_now()
    since = latest(changeset.data.reminded_at, DateTime.add(now, -1, :hour))

    changeset
    |> Ash.Changeset.force_change_attribute(:reminded_at, now)
    |> Ash.Changeset.after_action(fn _changeset, huddl -> send_due(huddl, since, now) end)
  end

  defp send_due(huddl, since, now) do
    huddl = Ash.load!(huddl, :group, authorize?: false)

    spots =
      HuddlAttendee
      |> Ash.Query.filter(huddl_id == ^huddl.id)
      |> Ash.Query.load(:user)
      |> Ash.read!(authorize?: false)

    # A time that had passed when someone RSVPd is skipped.
    going =
      for spot <- spots,
          is_nil(spot.waitlisted_at),
          do: {spot.user, latest(since, spot.rsvped_at)}

    answered = Enum.map(spots, & &1.user_id)

    open =
      for user <- RecipientHelpers.members_to_tell(huddl),
          user.id not in [huddl.published_by_id | answered],
          do: {user, since}

    with :ok <-
           remind(
             going,
             :huddl_reminder,
             Payload.huddl(huddl, [:starts_at, :time_zone]),
             huddl,
             now
           ),
         :ok <- remind(open, :huddl_coming_up, Payload.announcement(huddl), huddl, now),
         do: {:ok, huddl}
  end

  defp remind(people, trigger, payload, huddl, now) do
    people
    |> Enum.group_by(&due(&1, trigger, huddl, now), fn {user, _since} -> user.id end)
    |> Map.delete(nil)
    |> Enum.reduce_while(:ok, fn {due, user_ids}, :ok ->
      case Notifications.deliver_many(user_ids, due, payload) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  # When two of someone's times have come, they hear once, for the later one.
  defp due({user, since}, trigger, huddl, now) do
    trigger
    |> Triggers.chosen(user)
    |> Enum.filter(fn {_trigger, minutes} ->
      at = DateTime.add(huddl.starts_at, -minutes, :minute)
      DateTime.after?(at, since) and not DateTime.after?(at, now)
    end)
    |> Enum.min(fn -> nil end)
  end

  defp latest(a, b), do: Enum.max([a, b], DateTime)
end
