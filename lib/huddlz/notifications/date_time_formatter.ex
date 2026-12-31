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

  defp shift_or_default(datetime, time_zone) do
    case DateTime.shift_zone(datetime, normalize_time_zone(time_zone)) do
      {:ok, shifted} -> shifted
      _ -> DateTime.shift_zone!(datetime, @default_time_zone)
    end
  end

  defp normalize_time_zone(time_zone) when is_binary(time_zone) and time_zone != "", do: time_zone
  defp normalize_time_zone(_), do: @default_time_zone
end
