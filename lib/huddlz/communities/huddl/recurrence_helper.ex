defmodule Huddlz.Communities.Huddl.RecurrenceHelper do
  @moduledoc """
  Shared logic for generating and reconciling a recurring huddl series.

  Two entry points:

    * `regenerate_series/3` — used by the create-path worker to supply missing dates.
    * `reconcile_future_instances/3` — used by "edit all". Updates the existing
      future instances *in place* (preserving every RSVP/waitlist spot and
      notifying their subscribers), creates any newly-added dates, and removes
      dates that fall off the schedule according to their lifecycle state.
  """

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.Changes.NotifyNewInGroup
  alias Huddlz.Communities.Huddl.CopyDefaults
  alias Huddlz.Communities.Huddl.CoverCopy
  alias Huddlz.Communities.Huddl.GeneratedDate
  alias Huddlz.TimeZone

  @max_instances 104

  @doc "Whether every date on the current schedule has already been supplied."
  def generation_complete?(template) do
    case desired_occurrences(template, nil) do
      {:ok, dates} -> GeneratedDate.all_recorded?(template.id, Enum.map(dates, &elem(&1, 0)))
      {:error, _invalid_schedule} -> false
    end
  end

  @doc "Generate each scheduled date once, validating the whole schedule before starting."
  def regenerate_series(source, template, job_id \\ nil) do
    generate_dates(template, source, 0, job_id)
  end

  @doc """
  Reconciles the series' future instances to match `source` and `template`,
  preserving subscribers:

    * existing future instances are **updated in place** with what the edit changed
      (RSVPs untouched; the series change sends one summary per affected person).
      They keep their own day unless the edit changed the day or the frequency
    * dates added by extending the series are **created**, and the group is told
      about them in one message
    * published dates dropped by shortening the series / changing frequency are
      **cancelled** (their subscribers get the cancel notice and RSVP history remains)
    * unpublished dates dropped from the series are **destroyed**

  A date that was cancelled on its own stays cancelled.

  `edit` says what was done, and by whom:

    * `:actor` - the editor, who gets no update emails about dates they're attending
    * `:context` - passed on to the actions
    * `:previous` - the template before the edit
    * `:reschedule` - `:days` if the edit changed the day or the frequency, or else
      `:time` if it changed the start time, `:duration` if it only changed how long the
      huddlz last, or `nil`
    * `:changed` - the details the edit changed
    * `:new_cover?` - whether the edit gave `source` a new cover, which then replaces
      the cover of every later date that isn't cancelled
  """
  def reconcile_future_instances(source, template, edit) do
    # New dates are held where the source is, which may be in another time zone.
    template = %{template | time_zone: source.time_zone}

    with {:ok, desired} <- later_occurrences(template, source) do
      reconcile_desired_instances(source, template, desired, edit)
    end
  end

  # From the day after the source, which may have been moved to another time.
  defp later_occurrences(template, source) do
    desired_occurrences(template, local_date(source))
  end

  defp reconcile_desired_instances(source, template, desired, edit) do
    opts = [actor: edit.actor, authorize?: false, context: edit.context]

    {cancelled, existing} =
      source
      |> future_instances()
      |> Enum.sort_by(& &1.starts_at, DateTime)
      |> Enum.split_with(&Huddl.cancelled?/1)

    {retained, new_desired, obsolete_existing} =
      if edit.reschedule == :days do
        cancelled
        |> empty_places(existing, desired, source, template, edit.previous)
        |> Enum.concat(existing)
        |> match_occurrences(desired, template)
      else
        keep_occurrences(existing, desired, template, edit.previous)
      end

    details = source |> CopyDefaults.attributes() |> Map.take(edit.changed)

    retained = Enum.reject(retained, fn {instance, _date} -> Huddl.cancelled?(instance) end)

    for {instance, date} <- retained do
      times = new_times(edit, instance, date, template)
      update_instance!(instance, Map.merge(details, times), opts)
    end

    create_opts = automatic_opts(opts)

    added =
      Enum.map(
        new_desired,
        &insert_instance!(source, template, &1, Ash.UUID.generate(), create_opts)
      )

    kept = if edit.new_cover?, do: Enum.map(retained, &elem(&1, 0)), else: []

    # Before anything is removed: a dropped draft's picture files don't come back.
    with :ok <- copy_cover(source, added ++ kept, create_opts) do
      Enum.each(obsolete_existing, &remove_instance!(&1, opts))

      GeneratedDate.record(template.id, [source.starts_at | Enum.map(desired, &elem(&1, 0))])

      NotifyNewInGroup.announce_more_dates(added, edit.actor)
    end
  end

  # `Huddlz.Storage` logs what went wrong. Saving again is all an organizer can do.
  defp copy_cover(source, instances, opts) do
    with {:error, _reason} <-
           CoverCopy.copy_current(source.id, Enum.map(instances, & &1.id), opts) do
      {:error,
       field: :base, message: "The cover could not be saved on the later dates. Try saving again."}
    end
  end

  # Each date stays on its day, moved or not. Only days the series never had, or gets
  # from a later end, are new: another empty day had its date cancelled or moved.
  defp keep_occurrences(existing, desired, template, previous) do
    {until, previous_until} = {repeat_until_date(template), repeat_until_date(previous)}
    taken = MapSet.new(existing, &local_date/1)
    recorded = template.id |> GeneratedDate.recorded() |> MapSet.new(&local_date(&1, previous))

    {obsolete, retained} =
      if Date.before?(until, previous_until),
        do: Enum.split_with(existing, &Date.after?(local_date(&1), until)),
        else: {[], existing}

    new_desired =
      Enum.filter(desired, fn {starts_at, _ends_at} ->
        date = local_date(starts_at, template)
        date not in taken and (Date.after?(date, previous_until) or date not in recorded)
      end)

    {Enum.map(retained, &{&1, local_date(&1)}), new_desired, obsolete}
  end

  defp new_times(%{reschedule: nil}, _instance, _date, _template), do: %{}

  # Names the start as well, so that a place in another time zone doesn't move it.
  defp new_times(%{reschedule: :duration}, %{starts_at: starts_at}, _date, template),
    do: %{starts_at: starts_at, ends_at: DateTime.add(starts_at, duration(template))}

  # The template's time of day and duration, on the clock of where the instance is held.
  defp new_times(edit, instance, date, template) do
    time_zone =
      if :group_location_id in edit.changed, do: template.time_zone, else: instance.time_zone

    days = Date.diff(date, NaiveDateTime.to_date(template.starts_at_local))

    {:ok, {starts_at, ends_at}} =
      resolve_occurrence(
        NaiveDateTime.add(template.starts_at_local, days, :day),
        NaiveDateTime.add(template.ends_at_local, days, :day),
        time_zone
      )

    %{starts_at: starts_at, ends_at: ends_at}
  end

  # The dates cancelled one by one, so that no other date takes their place. Edits
  # of the series cancel dates too, but those are off its schedule or were replaced:
  # no more dates count than the schedule is missing.
  defp empty_places(cancelled, existing, desired, source, template, previous) do
    case later_occurrences(previous, source) do
      {:ok, scheduled} ->
        taken = MapSet.new(existing, &local_date/1)
        open = scheduled |> local_dates(previous) |> MapSet.difference(taken)

        # At another frequency a place only carries over to the very same day.
        open =
          if same_frequency?(previous, template),
            do: open,
            else: MapSet.intersection(open, local_dates(desired, template))

        cancelled
        |> Enum.filter(&(local_date(&1) in open))
        |> Enum.take(max(length(scheduled) - length(existing), 0))

      {:error, _invalid_schedule} ->
        []
    end
  end

  defp duration(template),
    do: NaiveDateTime.diff(template.ends_at_local, template.starts_at_local)

  defp same_frequency?(previous, template),
    do: {previous.interval, previous.unit} == {template.interval, template.unit}

  defp local_dates(occurrences, template),
    do: MapSet.new(occurrences, fn {starts_at, _ends_at} -> local_date(starts_at, template) end)

  defp local_date(huddl), do: local_date(huddl.starts_at, huddl)

  defp local_date(starts_at, %{time_zone: time_zone}),
    do: starts_at |> DateTime.shift_zone!(time_zone) |> DateTime.to_date()

  defp match_occurrences(existing, desired, template) do
    # Preserve exact calendar-date matches first so repairing a missing
    # occurrence never shifts a later RSVP onto the gap.
    existing_by_date = Map.new(existing, &{local_date(&1), &1})

    {exact_matches, unmatched_desired, _remaining} =
      Enum.reduce(desired, {[], [], existing_by_date}, fn desired_occurrence,
                                                          {matches, unmatched, remaining} ->
        {starts_at, _ends_at} = desired_occurrence

        case Map.pop(remaining, local_date(starts_at, template)) do
          {nil, remaining} ->
            {matches, [desired_occurrence | unmatched], remaining}

          {instance, remaining} ->
            {[{instance, desired_occurrence} | matches], unmatched, remaining}
        end
      end)

    unmatched_desired = Enum.reverse(unmatched_desired)

    unmatched_existing =
      Enum.sort_by(existing -- Enum.map(exact_matches, &elem(&1, 0)), & &1.starts_at, DateTime)

    # Pair anything left in chronological order. This preserves row identity
    # when an edit shifts the whole schedule to dates with no exact matches.
    {paired_existing, obsolete_existing} =
      Enum.split(unmatched_existing, length(unmatched_desired))

    {paired_desired, new_desired} =
      Enum.split(unmatched_desired, length(paired_existing))

    retained =
      for {instance, {starts_at, _ends_at}} <-
            Enum.reverse(exact_matches) ++ Enum.zip(paired_existing, paired_desired),
          do: {instance, local_date(starts_at, template)}

    {retained, new_desired, obsolete_existing}
  end

  @doc "Generate the template's later dates, preserving local calendar time."
  def generate_huddlz_from_template(template, source, count \\ 0) do
    generate_dates(template, source, count, nil)
  end

  defp generate_dates(template, source, count, job_id) do
    with {:ok, occurrences} <- desired_occurrences(template, nil, count) do
      # Avoid storage I/O for completed dates on a retry. The claim under
      # the group lock still decides which worker supplies a missing date.
      occurrences
      |> Stream.with_index(count + 1)
      |> Stream.reject(fn {{starts_at, _}, _} ->
        GeneratedDate.recorded?(template.id, starts_at)
      end)
      |> Enum.each(fn {occurrence, index} ->
        generate_date!(template, source, occurrence, index, job_id)
      end)

      # The dates are made in plain database transactions, which announce
      # nothing, so the group's open pages and Discover hear about all of them here.
      Enum.each(
        ["huddl:group:#{source.group_id}", "huddl:published"],
        &Phoenix.PubSub.broadcast(Huddlz.PubSub, &1, {:huddl_changed, source.id})
      )
    end
  end

  defp generate_date!(template, source, {starts_at, _ends_at} = occurrence, index, job_id) do
    id = Ash.UUID.generate()
    opts = automatic_opts([])
    still_scheduled? = &(desired_occurrence(&1, index, nil) == {:ok, occurrence})

    destination = if job_id, do: {:series_slot, job_id, starts_at}, else: id

    CoverCopy.with_current_copy(source.id, id, destination, fn cover ->
      GeneratedDate.generate_once!(template, starts_at, still_scheduled?, fn ->
        insert_instance!(source, template, occurrence, id, opts)
        CoverCopy.attach(cover, opts) |> check_copy!()
      end)
    end)
    |> check_copy!()
  end

  @doc false
  # Later instances in the series, read through the dedicated visibility-free
  # action so a private series is reached in full regardless of actor. Only
  # the source's own group is read.
  def future_instances(source) do
    Huddl
    |> Ash.Query.for_read(:siblings_in_series, %{
      huddl_template_id: source.huddl_template_id,
      group_id: source.group_id,
      starting_after: source.starts_at
    })
    |> Ash.read!(authorize?: false)
  end

  # The start/end times the series should have after `starting_after`, capped at
  # @max_instances.
  defp desired_occurrences(template, starting_after, count \\ 0) do
    Stream.iterate(count + 1, &(&1 + 1))
    |> Stream.map(&desired_occurrence(template, &1, starting_after))
    |> Stream.reject(&(&1 == :skip))
    |> Stream.take(@max_instances - count)
    |> Enum.reduce_while([], fn occurrence, acc ->
      case occurrence do
        {:ok, occurrence} -> {:cont, [occurrence | acc]}
        {:error, reason} -> {:halt, {:error, reason}}
        :done -> {:halt, {:ok, Enum.reverse(acc)}}
      end
    end)
    |> case do
      occurrences when is_list(occurrences) -> {:ok, Enum.reverse(occurrences)}
      result -> result
    end
  end

  defp desired_occurrence(template, index, starting_after) do
    starts_at_local = occurrence_datetime(template.starts_at_local, template, index)
    ends_at_local = NaiveDateTime.add(starts_at_local, duration(template))

    cond do
      Date.after?(NaiveDateTime.to_date(starts_at_local), repeat_until_date(template)) ->
        :done

      starting_after && not Date.after?(NaiveDateTime.to_date(starts_at_local), starting_after) ->
        :skip

      true ->
        resolve_occurrence(starts_at_local, ends_at_local, template.time_zone)
    end
  end

  defp automatic_opts(opts) do
    context = Keyword.get(opts, :context, %{})
    metadata = Map.put(context[:paper_trail_metadata] || %{}, :automatic?, true)
    Keyword.put(opts, :context, Map.put(context, :paper_trail_metadata, metadata))
  end

  defp insert_instance!(source, template, {starts_at, ends_at}, id, opts) do
    # Instances follow the series wherever it lands, including into the past
    # when an organizer edits an earlier huddl, so they skip FutureStart.
    # Which series a huddl belongs to is not an input callers can supply, so
    # it travels as a private argument.
    create_opts =
      opts
      |> Keyword.put(:context, Map.put(opts[:context], :allow_past_start?, true))
      |> Keyword.put(:private_arguments, %{series_template_id: template.id})

    Huddl
    |> Ash.Changeset.new()
    |> Ash.Changeset.for_create(
      :create,
      new_instance_attrs(source, starts_at, ends_at),
      create_opts
    )
    |> Ash.Changeset.force_change_attribute(:id, id)
    # Preserve series authorship after SetCreatorToActor runs, while the
    # initiating editor remains the actor for audit attribution.
    |> Ash.Changeset.before_action(fn changeset ->
      Ash.Changeset.force_change_attribute(changeset, :creator_id, source.creator_id)
    end)
    |> Ash.create!(authorize?: false)
  end

  defp check_copy!(:ok), do: :ok
  defp check_copy!(:skipped), do: :ok
  defp check_copy!({:error, %{__exception__: true} = error}), do: raise(error)

  defp check_copy!({:error, reason}),
    do: raise("failed to copy recurring huddl image: #{inspect(reason)}")

  defp destroy_instance!(instance, opts) do
    instance.id
    |> Communities.list_huddl_cover_images(authorize?: false)
    |> then(fn
      {:ok, images} ->
        Enum.each(images, fn image ->
          image
          |> Ash.Changeset.for_destroy(:hard_delete, %{}, opts)
          |> Ash.destroy!(authorize?: false)
        end)

      {:error, error} ->
        raise error
    end)

    instance
    |> Ash.Changeset.for_destroy(:destroy, %{}, opts)
    |> Ash.destroy!(authorize?: false)
  end

  defp remove_instance!(%{cancelled_at: %DateTime{}}, _opts), do: :ok

  defp remove_instance!(%{published_at: nil} = draft, opts) do
    destroy_instance!(draft, opts)
  end

  defp remove_instance!(published, opts) do
    Communities.cancel_huddl!(published, nil, opts)
  end

  # Updates a kept instance in place via the :update action with
  # edit_type "instance", so the per-instance update notification emails this
  # occurrence's subscribers without re-triggering series reconciliation.
  defp update_instance!(_instance, changes, _opts) when changes == %{}, do: :ok

  defp update_instance!(instance, changes, opts) do
    instance
    |> Ash.Changeset.new()
    |> Ash.Changeset.set_argument(:suppress_update_notification, true)
    |> Ash.Changeset.for_update(:update, Map.put(changes, :edit_type, "instance"), opts)
    |> Ash.update!(authorize?: false)
  end

  defp new_instance_attrs(source, starts_at, ends_at) do
    source
    |> CopyDefaults.attributes()
    |> Map.merge(%{
      starts_at: starts_at,
      ends_at: ends_at,
      group_id: source.group_id,
      draft: Huddl.draft?(source)
    })
  end

  defp occurrence_datetime(datetime, %{interval: interval, unit: :week}, index) do
    NaiveDateTime.shift(datetime, week: interval * index)
  end

  # Anchor each shift to the selected day, so Jan 31 becomes Feb 28/29 then Mar 31.
  defp occurrence_datetime(datetime, %{interval: interval, unit: :month}, index) do
    NaiveDateTime.shift(datetime, month: interval * index)
  end

  defp repeat_until_date(%{repeat_until: %Date{} = date}), do: date
  defp repeat_until_date(%{repeat_until: datetime}), do: DateTime.to_date(datetime)

  defp resolve_occurrence(starts_at_local, ends_at_local, time_zone) do
    with {:ok, starts_at} <- resolve_local(starts_at_local, time_zone),
         {:ok, ends_at} <- resolve_local(ends_at_local, time_zone) do
      {:ok,
       {
         DateTime.shift_zone!(starts_at, "Etc/UTC"),
         DateTime.shift_zone!(ends_at, "Etc/UTC")
       }}
    end
  end

  defp resolve_local(local, time_zone) do
    case TimeZone.resolve_local(local, time_zone) do
      {:ok, datetime} ->
        {:ok, datetime}

      {:error, :daylight_saving_gap} ->
        {:error, "recurring huddl time #{local} does not exist in #{time_zone}"}

      {:error, reason} ->
        {:error, "could not resolve recurring huddl time in #{time_zone}: #{inspect(reason)}"}
    end
  end
end
