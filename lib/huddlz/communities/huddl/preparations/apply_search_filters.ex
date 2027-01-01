defmodule Huddlz.Communities.Huddl.Preparations.ApplySearchFilters do
  @moduledoc """
  Applies search filters to huddl queries including text search, date filtering, and huddl-type filtering.
  """
  use Ash.Resource.Preparation
  require Ash.Query

  alias Ash.Error.Query.InvalidArgument
  alias Huddlz.TimeZone

  @meters_per_mile 1609.344
  @calendar_periods [:today, :tomorrow, :this_weekend, :this_week, :this_month]

  def prepare(query, _opts, context) do
    query
    |> apply_lifecycle_filter()
    |> apply_text_filter()
    |> apply_date_filter()
    |> apply_event_type_filter()
    |> apply_location_filter()
    |> apply_relationship_filter(context)
    |> Ash.Query.default_sort(starts_at: :asc)
  end

  defp apply_lifecycle_filter(query) do
    case Ash.Query.get_argument(query, :relationship) do
      relationship when relationship in [:hosting, :attending, :waitlisted] ->
        Ash.Query.filter(query, published)

      _ ->
        Ash.Query.filter(query, published and not cancelled)
    end
  end

  defp apply_text_filter(query) do
    case Ash.Query.get_argument(query, :query) do
      nil ->
        query

      "" ->
        query

      search_query ->
        Ash.Query.filter(
          query,
          contains(title, ^search_query) or contains(searchable_details, ^search_query)
        )
    end
  end

  defp apply_date_filter(query) do
    date_filter = Ash.Query.get_argument(query, :date_filter)
    now = Ash.Query.get_argument(query, :now) || DateTime.utc_now()
    time_zone = Ash.Query.get_argument(query, :search_time_zone)

    if date_filter in @calendar_periods and not TimeZone.canonical?(time_zone) do
      Ash.Query.add_error(
        query,
        InvalidArgument.exception(
          field: :search_time_zone,
          message: "search time zone must be resolved for calendar-period filters",
          value: time_zone
        )
      )
    else
      filter_by_date(query, date_filter, now, time_zone)
    end
  end

  # Include in-progress huddlz.
  defp filter_by_date(query, :upcoming, now, _time_zone),
    do: Ash.Query.filter(query, ends_at > ^now)

  defp filter_by_date(query, :past, now, _time_zone),
    do: Ash.Query.filter(query, ends_at < ^now)

  # A huddl is part of every day it is on, but not once it has ended.
  defp filter_by_date(query, period, now, time_zone) when period in @calendar_periods do
    today = now |> DateTime.shift_zone!(time_zone) |> DateTime.to_date()
    {first, last} = days(period, today)
    from = Enum.max([now, start_of_day(first, time_zone)], DateTime)
    until = start_of_day(Date.add(last, 1), time_zone)

    Ash.Query.filter(query, ends_at > ^from and starts_at < ^until)
  end

  defp filter_by_date(query, _date_filter, _now, _time_zone), do: query

  # The first and last day to look at. Huddlz that have ended are left out
  # anyway, so a week or month under way can start today.
  defp days(:today, today), do: {today, today}

  defp days(:tomorrow, today) do
    tomorrow = Date.add(today, 1)
    {tomorrow, tomorrow}
  end

  defp days(:this_weekend, today) do
    sunday = Date.end_of_week(today)
    {Date.add(sunday, -1), sunday}
  end

  defp days(:this_week, today), do: {today, Date.end_of_week(today, :sunday)}
  defp days(:this_month, today), do: {today, Date.end_of_month(today)}

  # Where the clocks change at midnight, a day can start an hour later or have
  # two midnights.
  defp start_of_day(date, time_zone) do
    start =
      case DateTime.new(date, ~T[00:00:00], time_zone) do
        {:ok, midnight} -> midnight
        {:ambiguous, first_midnight, _second} -> first_midnight
        {:gap, _before, just_after} -> just_after
      end

    DateTime.shift_zone!(start, "Etc/UTC")
  end

  defp apply_event_type_filter(query) do
    case Ash.Query.get_argument(query, :event_type) do
      nil -> query
      event_type -> Ash.Query.filter(query, event_type == ^event_type)
    end
  end

  defp apply_location_filter(query) do
    lat = Ash.Query.get_argument(query, :search_latitude)
    lng = Ash.Query.get_argument(query, :search_longitude)

    if is_number(lat) and is_number(lng) do
      query
      |> Ash.Query.set_context(%{search_origin: {lat, lng}})
      |> Ash.Query.filter(has_readable_group)
      |> limit_distance(lat, lng, Ash.Query.get_argument(query, :distance_miles))
    else
      query
    end
  end

  # Anyone can join a virtual huddl from where they are, so the distance limit
  # only applies to huddlz with a place to travel to.
  defp limit_distance(query, lat, lng, distance_miles) when is_integer(distance_miles) do
    distance_meters = distance_miles * @meters_per_mile

    Ash.Query.filter(
      query,
      event_type == :virtual or
        fragment(
          "ST_DWithin(ST_SetSRID(ST_MakePoint(?, ?), 4326)::geography, ST_SetSRID(ST_MakePoint(?, ?), 4326)::geography, ?)",
          longitude,
          latitude,
          ^lng,
          ^lat,
          ^distance_meters
        )
    )
  end

  # Without a distance there is no limit. An unusable one is still here as it
  # was sent, and the query already carries its error.
  defp limit_distance(query, _lat, _lng, _distance_miles), do: query

  defp apply_relationship_filter(query, %{actor: nil}) do
    # An anonymous actor cannot host or attend anything; force an empty result
    # rather than ignoring the relationship filter (which would silently broaden
    # the query and leak unrelated huddlz to API consumers).
    case Ash.Query.get_argument(query, :relationship) do
      relationship when relationship in [:hosting, :attending, :waitlisted, :member] ->
        Ash.Query.filter(query, false)

      _ ->
        query
    end
  end

  defp apply_relationship_filter(query, %{actor: actor}) do
    case Ash.Query.get_argument(query, :relationship) do
      :hosting ->
        Ash.Query.filter(query, creator_id == ^actor.id)

      :attending ->
        Ash.Query.filter(
          query,
          exists(attendees, user_id == ^actor.id and is_nil(waitlisted_at))
        )

      :waitlisted ->
        Ash.Query.filter(
          query,
          exists(attendees, user_id == ^actor.id and not is_nil(waitlisted_at))
        )

      :member ->
        Ash.Query.filter(
          query,
          group.owner_id == ^actor.id or exists(group.group_members, user_id == ^actor.id)
        )

      _ ->
        query
    end
  end
end
