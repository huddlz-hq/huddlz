defmodule Huddlz.Communities.Huddl.RecurrenceHelper do
  @moduledoc """
  Shared logic for generating and reconciling a recurring huddl series.

  Two entry points:

    * `regenerate_series/2` — used by the create-path worker. Clears and rebuilds
      the future instances. Safe because freshly-created series have no
      subscribers to lose.
    * `reconcile_future_instances/3` — used by "edit all". Updates the existing
      future instances *in place* (preserving every RSVP/waitlist spot and
      notifying their subscribers), creates any newly-added dates, and removes
      dates that fall off the schedule according to their lifecycle state.
  """

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl
  alias Huddlz.Communities.Huddl.CoverCopy
  alias Huddlz.TimeZone

  @max_instances 104

  # Fields copied from the source huddl onto every generated/reconciled instance.
  @copied_attrs [
    :event_type,
    :title,
    :description,
    :group_location_id,
    :virtual_link,
    :is_private,
    :thumbnail_url,
    :max_attendees
  ]

  @doc """
  Clears every later instance in the series and regenerates them from `source`.
  Idempotent, so a retried create-path Oban job rebuilds rather than duplicates.
  Only appropriate when the instances have no subscribers (create path) — it
  cascade-deletes RSVPs. "Edit all" uses `reconcile_future_instances/3` instead.
  """
  def regenerate_series(source, template) do
    with {:ok, _occurrences} <- desired_occurrences(template) do
      source |> future_instances() |> Enum.each(&destroy_instance!(&1))
      generate_huddlz_from_template(template, source)
    end
  end

  @doc """
  Reconciles the series' future instances to match `source` and `template`,
  preserving subscribers:

    * existing future instances are **updated in place** to the source's fields
      and recomputed times (RSVPs untouched; the series change sends one summary
      per affected person)
    * dates added by extending the series are **created**
    * published dates dropped by shortening the series / changing frequency are
      **cancelled** (their subscribers get the cancel notice and RSVP history remains)
    * unpublished dates dropped from the series are **destroyed**

  `actor` is the editor; it is threaded through so they are excluded from the
  update emails for instances they're attending.
  """
  def reconcile_future_instances(source, template, actor, context \\ %{}) do
    opts = [actor: actor, authorize?: false, context: context]

    starting_after =
      source.starts_at |> DateTime.shift_zone!(template.time_zone) |> DateTime.to_naive()

    with {:ok, desired} <- desired_occurrences(template, starting_after) do
      reconcile_desired_instances(source, template, opts, desired)
    end
  end

  defp reconcile_desired_instances(source, template, opts, desired) do
    existing =
      source
      |> future_instances()
      |> Enum.reject(&Huddl.cancelled?/1)
      |> Enum.sort_by(& &1.starts_at, DateTime)

    {retained, new_desired, obsolete_existing} = match_occurrences(existing, desired)

    Enum.each(retained, fn {instance, {starts_at, ends_at}} ->
      update_instance!(instance, source, starts_at, ends_at, opts)
    end)

    Enum.each(new_desired, fn {starts_at, ends_at} ->
      create_instance!(source, template, starts_at, ends_at, opts)
    end)

    Enum.each(obsolete_existing, &remove_instance!(&1, opts))

    :ok
  end

  defp match_occurrences(existing, desired) do
    # Preserve exact calendar-date matches first so repairing a missing
    # occurrence never shifts a later RSVP onto the gap.
    existing_by_date = Map.new(existing, &{DateTime.to_date(&1.starts_at), &1})

    {exact_matches, unmatched_desired, remaining_by_date} =
      Enum.reduce(desired, {[], [], existing_by_date}, fn desired_occurrence,
                                                          {matches, unmatched, remaining} ->
        {starts_at, _ends_at} = desired_occurrence

        case Map.pop(remaining, DateTime.to_date(starts_at)) do
          {nil, remaining} ->
            {matches, [desired_occurrence | unmatched], remaining}

          {instance, remaining} ->
            {[{instance, desired_occurrence} | matches], unmatched, remaining}
        end
      end)

    unmatched_desired = Enum.reverse(unmatched_desired)

    unmatched_existing =
      remaining_by_date |> Map.values() |> Enum.sort_by(& &1.starts_at, DateTime)

    # Pair anything left in chronological order. This preserves row identity
    # when an edit shifts the whole schedule to dates with no exact matches.
    {paired_existing, obsolete_existing} =
      Enum.split(unmatched_existing, length(unmatched_desired))

    {paired_desired, new_desired} =
      Enum.split(unmatched_desired, length(paired_existing))

    retained = Enum.reverse(exact_matches) ++ Enum.zip(paired_existing, paired_desired)

    {retained, new_desired, obsolete_existing}
  end

  @doc """
  Recursively generates future huddlz based on the template's frequency and
  repeat_until date. Each new huddl copies the source huddl's properties and
  advances the start/end times by the appropriate interval.

  Monthly huddlz retain the selected local calendar day. Short months use their
  final day; later months restore the selected day when it exists again.

  Stops after `@max_instances` (#{@max_instances}) to prevent unbounded generation.
  """
  def generate_huddlz_from_template(template, source, count \\ 0)

  def generate_huddlz_from_template(_template, _source, count) when count >= @max_instances,
    do: :ok

  def generate_huddlz_from_template(template, source, count) do
    case desired_occurrence(template, count + 1) do
      {:ok, {starts_at, ends_at}} ->
        create_instance!(source, template, starts_at, ends_at)
        generate_huddlz_from_template(template, source, count + 1)

      {:error, _reason} = error ->
        error

      :done ->
        :ok
    end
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

  @doc """
  Whether the source's series lies wholly within the source's group.

  A series has no group of its own: it is the group of the huddlz that carry
  it. If any of them sits in another group the series is not this group's
  alone to change, so whole-series work must not touch its schedule.
  """
  def series_within_group?(%Huddl{huddl_template_id: template_id, group_id: group_id})
      when not is_nil(template_id) do
    not (Huddl
         |> Ash.Query.for_read(:strays_in_series, %{
           huddl_template_id: template_id,
           group_id: group_id
         })
         |> Ash.exists?(authorize?: false))
  end

  # The start/end times the series should have, from the source forward, capped
  # at @max_instances. Times shift with the source, so editing the time moves
  # every future occurrence.
  defp desired_occurrences(template, starting_after \\ nil) do
    1..@max_instances
    |> Enum.reduce_while([], fn k, acc ->
      case desired_occurrence(template, k, starting_after) do
        {:ok, occurrence} -> {:cont, [occurrence | acc]}
        :skip -> {:cont, acc}
        {:error, reason} -> {:halt, {:error, reason}}
        :done -> {:halt, {:ok, Enum.reverse(acc)}}
      end
    end)
    |> case do
      occurrences when is_list(occurrences) -> {:ok, Enum.reverse(occurrences)}
      result -> result
    end
  end

  defp desired_occurrence(template, index, starting_after \\ nil) do
    starts_at_local = occurrence_datetime(template.starts_at_local, template, index)
    duration = NaiveDateTime.diff(template.ends_at_local, template.starts_at_local, :second)
    ends_at_local = NaiveDateTime.add(starts_at_local, duration, :second)

    cond do
      Date.after?(NaiveDateTime.to_date(starts_at_local), repeat_until_date(template)) ->
        :done

      starting_after && not NaiveDateTime.after?(starts_at_local, starting_after) ->
        :skip

      true ->
        resolve_occurrence(starts_at_local, ends_at_local, template.time_zone)
    end
  end

  defp create_instance!(source, template, starts_at, ends_at, opts \\ []) do
    context = Keyword.get(opts, :context, %{})
    metadata = Map.put(context[:paper_trail_metadata] || %{}, :automatic?, true)

    # Instances follow the series wherever it lands, including into the past
    # when an organizer edits an earlier huddl, so they skip FutureStart.
    # Which series a huddl belongs to is not an input callers can supply, so
    # it travels as a private argument.
    create_opts =
      opts
      |> Keyword.put(:context, Map.put(context, :allow_past_start?, true))
      |> Keyword.put(:private_arguments, %{series_template_id: template.id})

    instance =
      Huddl
      |> Ash.Changeset.new()
      |> Ash.Changeset.for_create(
        :create,
        new_instance_attrs(source, starts_at, ends_at),
        create_opts
      )
      |> Ash.Changeset.set_context(%{paper_trail_metadata: metadata})
      # Preserve series authorship after SetCreatorToActor runs, while the
      # initiating editor remains the actor for audit attribution. This hook
      # is internal; public creation still derives its creator from the actor.
      |> Ash.Changeset.before_action(fn changeset ->
        Ash.Changeset.force_change_attribute(changeset, :creator_id, source.creator_id)
      end)
      |> Ash.create!(authorize?: false)

    copy_current_image!(source, instance, metadata, opts)
    instance
  end

  defp copy_current_image!(source, instance, metadata, opts) do
    context = Map.put(Keyword.get(opts, :context, %{}), :paper_trail_metadata, metadata)

    case CoverCopy.copy_current(source.id, instance.id, Keyword.put(opts, :context, context)) do
      :ok -> :ok
      {:error, %{__exception__: true} = error} -> raise error
      {:error, reason} -> raise "failed to copy recurring huddl image: #{inspect(reason)}"
    end
  end

  defp destroy_instance!(
         instance,
         opts \\ [authorize?: false, context: %{paper_trail_metadata: %{automatic?: true}}]
       ) do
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
  defp update_instance!(instance, source, starts_at, ends_at, opts) do
    instance
    |> Ash.Changeset.new()
    |> Ash.Changeset.set_argument(:suppress_update_notification, true)
    |> Ash.Changeset.for_update(
      :update,
      instance_attrs(source, starts_at, ends_at) |> Map.put(:edit_type, "instance"),
      opts
    )
    |> Ash.update!(authorize?: false)
  end

  defp instance_attrs(source, starts_at, ends_at) do
    @copied_attrs
    |> Map.new(fn attr -> {attr, Map.fetch!(source, attr)} end)
    |> Map.merge(%{starts_at: starts_at, ends_at: ends_at})
  end

  defp new_instance_attrs(source, starts_at, ends_at) do
    source
    |> instance_attrs(starts_at, ends_at)
    |> Map.merge(%{group_id: source.group_id, draft: Huddl.draft?(source)})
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
