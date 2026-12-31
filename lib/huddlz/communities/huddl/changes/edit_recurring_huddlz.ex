defmodule Huddlz.Communities.Huddl.Changes.EditRecurringHuddlz do
  @moduledoc """
  Propagates an "edit all" to the rest of a recurring series.

  Updates every later instance **in place** with what the edit changed, so what was
  changed on one date alone stays, subscribers keep their RSVPs, and each affected
  person gets one useful series summary (see
  `RecurrenceHelper.reconcile_future_instances/3`). It never
  deletes-and-recreates occupied occurrences.
  """
  use Ash.Resource.Change

  alias Huddlz.Communities.Huddl.Changes.NotifyMeaningfulUpdate
  alias Huddlz.Communities.Huddl.Changes.RecipientHelpers
  alias Huddlz.Communities.Huddl.Changes.SeriesRsvpTarget
  alias Huddlz.Communities.Huddl.CopyDefaults
  alias Huddlz.Communities.Huddl.RecurrenceHelper
  alias Huddlz.Communities.HuddlTemplate
  alias Huddlz.Notifications

  def change(changeset, _opts, context) do
    actor = context.actor
    changed_fields = NotifyMeaningfulUpdate.changed_fields(changeset)

    Ash.Changeset.after_action(changeset, fn _changeset, huddl ->
      if Ash.Changeset.get_argument(changeset, :edit_type) == "all" do
        reconcile_series(changeset, huddl, actor, changed_fields)
      else
        {:ok, huddl}
      end
    end)
  end

  defp reconcile_series(changeset, huddl, actor, changed_fields) do
    repeat_until = Ash.Changeset.get_argument(changeset, :repeat_until)
    frequency = Ash.Changeset.get_argument(changeset, :frequency)

    # The update result doesn't carry loaded relationships, and API/GraphQL
    # callers may not have preloaded the template, so load it here.
    huddl = Ash.load!(huddl, :huddl_template, authorize?: false)

    case huddl.huddl_template do
      nil ->
        # Membership can change between form validation and the accepted update.
        NotifyMeaningfulUpdate.notify_one(changeset, huddl, changed_fields)

      previous ->
        changed_fields = schedule_field(previous, repeat_until, frequency) ++ changed_fields
        rescheduled? = rescheduled?(changeset) or frequency_changed?(previous, frequency)

        # The date being edited may have been moved on its own, so it only sets the
        # schedule of the series when the edit changes when it is.
        schedule =
          if rescheduled?,
            do: series_schedule(previous, changeset.data, huddl, frequency),
            else: %{}

        {:ok, huddl_template} =
          previous
          |> Ash.Changeset.for_update(
            :update,
            Map.merge(schedule, %{
              repeat_until: repeat_until,
              frequency: frequency
            }),
            Huddlz.Audit.nested_opts(changeset)
          )
          |> Ash.update(authorize?: false)

        # Synchronous: "edit all" is a rare organizer action, bounded at the
        # series cap, and immediate consistency is preferable here. The create
        # path defers its fan-out to RegenerateRecurringSeries instead.
        case RecurrenceHelper.reconcile_future_instances(huddl, huddl_template, %{
               actor: actor,
               context: %{paper_trail_metadata: changeset.context[:paper_trail_metadata] || %{}},
               previous: previous,
               rescheduled?: rescheduled?,
               changed: CopyDefaults.changed(changeset)
             }) do
          :ok ->
            notify_series(huddl, actor, changed_fields)
            {:ok, huddl}

          {:error, reason} ->
            {:error, reason}
        end
    end
  end

  defp series_schedule(%{unit: :month} = template, original, huddl, frequency)
       when frequency in [nil, :monthly, "monthly"] do
    previous = HuddlTemplate.wall_clock_schedule(original)
    schedule = HuddlTemplate.wall_clock_schedule(huddl)

    if NaiveDateTime.to_date(previous.starts_at_local) ==
         NaiveDateTime.to_date(schedule.starts_at_local) do
      # A clamped February occurrence does not replace the selected monthly day.
      # Keep the anchor date while accepting edits to the local time and duration.
      days =
        Date.diff(
          NaiveDateTime.to_date(template.starts_at_local),
          NaiveDateTime.to_date(schedule.starts_at_local)
        )

      %{
        schedule
        | starts_at_local: NaiveDateTime.add(schedule.starts_at_local, days, :day),
          ends_at_local: NaiveDateTime.add(schedule.ends_at_local, days, :day)
      }
    else
      schedule
    end
  end

  defp series_schedule(_template, _original, huddl, _frequency) do
    HuddlTemplate.wall_clock_schedule(huddl)
  end

  defp schedule_field(template, repeat_until, frequency) do
    if ends_sooner?(template, repeat_until) or frequency_changed?(template, frequency),
      do: [:schedule],
      else: []
  end

  defp rescheduled?(changeset) do
    Enum.any?(
      [:starts_at, :ends_at, :time_zone],
      &Ash.Changeset.changing_attribute?(changeset, &1)
    )
  end

  # Ending later changes nobody's plans: `RecurrenceHelper` tells the group about
  # the dates it adds.
  defp ends_sooner?(_template, nil), do: false

  defp ends_sooner?(template, repeat_until) do
    Date.before?(repeat_until, DateTime.to_date(template.repeat_until))
  end

  defp frequency_changed?(_template, nil), do: false

  defp frequency_changed?(template, frequency) do
    to_string(HuddlTemplate.cadence(template)) != to_string(frequency)
  end

  # As for a single huddl, a new limit alone is no news for the people going.
  defp notify_series(_huddl, _actor, fields) when fields in [[], [:max_attendees]], do: :ok

  defp notify_series(huddl, actor, changed_fields) do
    huddl = Ash.load!(huddl, :group, authorize?: false)
    actor_id = if actor, do: actor.id

    huddl
    |> RecipientHelpers.series_rsvp_targets(exclude: actor_id)
    |> Map.new(fn %SeriesRsvpTarget{
                    user_id: user_id,
                    next_huddl: target,
                    calendar_huddlz: targets
                  } ->
      calendar_huddlz =
        targets
        |> Enum.map(&NotifyMeaningfulUpdate.payload(&1, huddl.group, changed_fields))

      payload =
        target
        |> NotifyMeaningfulUpdate.payload(huddl.group, changed_fields)
        |> Map.put("series_id", huddl.huddl_template_id)
        |> Map.put("calendar_huddlz", calendar_huddlz)

      {user_id, payload}
    end)
    |> Notifications.deliver_series_summaries()
  end
end
