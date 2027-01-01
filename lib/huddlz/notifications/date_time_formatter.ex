defmodule Huddlz.Notifications.DateTimeFormatter do
  @moduledoc """
  Shared date/time formatting for notification copy.
  """

  @default_time_zone "Etc/UTC"
  @starts_at_format "%a %b %-d, %Y at %-I:%M %p %Z"
  @date_format "%b %d, %Y"

  def time_zone_from_payload(%{"time_zone" => time_zone}), do: time_zone
  def time_zone_from_payload(%{"timezone" => time_zone}), do: time_zone
  def time_zone_from_payload(_), do: nil

  def format_starts_at(%DateTime{} = datetime, time_zone \\ @default_time_zone) do
    datetime
    |> shift_or_default(time_zone)
    |> Calendar.strftime(@starts_at_format)
  end

  def format_starts_at_iso(iso, time_zone \\ @default_time_zone, fallback \\ "the scheduled time")

  def format_starts_at_iso(iso, time_zone, fallback) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, datetime, _offset} -> format_starts_at(datetime, time_zone)
      _ -> fallback
    end
  end

  def format_starts_at_iso(_, _, fallback), do: fallback

  def format_date_iso(iso, time_zone \\ @default_time_zone, fallback \\ nil)

  def format_date_iso(iso, time_zone, fallback) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, datetime, _offset} ->
        datetime
        |> shift_or_default(time_zone)
        |> Calendar.strftime(@date_format)

      _ ->
        fallback
    end
  end

  def format_date_iso(_, _, fallback), do: fallback

  @doc "How often the payload's huddl repeats, and `nil` for one that isn't announced as a series."
  @spec every(map()) :: String.t() | nil
  def every(%{"repeats" => "weekly"}), do: "every week"
  def every(%{"repeats" => "every_two_weeks"}), do: "every two weeks"
  def every(%{"repeats" => "monthly"}), do: "every month"
  def every(_payload), do: nil

  @doc """
  `"today"` or `"tomorrow"` when that is the day `datetime` falls on in
  `time_zone`, and `nil` for any other. A day can be shorter than 24 hours, so a
  reminder sent a day ahead can be about neither.
  """
  @spec day_word(DateTime.t(), String.t() | nil, DateTime.t()) :: String.t() | nil
  def day_word(%DateTime{} = datetime, time_zone, now \\ DateTime.utc_now()) do
    [date, today] =
      Enum.map([datetime, now], &(&1 |> shift_or_default(time_zone) |> DateTime.to_date()))

    case Date.diff(date, today) do
      0 -> "today"
      1 -> "tomorrow"
      _ -> nil
    end
  end

  @doc """
  How near a huddl is, to head a reminder with and to say in a sentence:
  `{"Tomorrow", "starts tomorrow"}`. In its last two hours it is starting soon,
  and past tomorrow it goes by its date.
  """
  @spec countdown(DateTime.t(), String.t() | nil, DateTime.t()) :: {String.t(), String.t()}
  def countdown(%DateTime{} = starts_at, time_zone, now \\ DateTime.utc_now()) do
    cond do
      DateTime.diff(starts_at, now, :minute) <= 120 ->
        {"Starting soon", "starts soon"}

      day = day_word(starts_at, time_zone, now) ->
        {String.capitalize(day), "starts #{day}"}

      true ->
        date = starts_at |> shift_or_default(time_zone) |> Calendar.strftime("%a %b %-d")
        {date, "starts on #{date}"}
    end
  end

  @doc ~s(A number of minutes in the largest unit it is a whole number of: `"1 week"`, `"5 hours"`.)
  @spec span(pos_integer()) :: String.t()
  def span(minutes) do
    {unit, size} =
      Enum.find([{"week", 10_080}, {"day", 1440}, {"hour", 60}, {"minute", 1}], fn {_unit, size} ->
        rem(minutes, size) == 0
      end)

    count = div(minutes, size)
    "#{count} #{unit}#{if count != 1, do: "s"}"
  end

  defp shift_or_default(datetime, time_zone) do
    case DateTime.shift_zone(datetime, normalize_time_zone(time_zone)) do
      {:ok, shifted} -> shifted
      _ -> DateTime.shift_zone!(datetime, @default_time_zone)
    end
  end

  defp normalize_time_zone(time_zone) when is_binary(time_zone) and time_zone != "", do: time_zone
  defp normalize_time_zone(_), do: @default_time_zone
end
