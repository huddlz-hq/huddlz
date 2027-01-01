defmodule Huddlz.Social.Post do
  @moduledoc """
  The words a social post carries. One fixed shape, no templating: the
  connection's opening line if it has one, the huddl's title, when it is
  (day-of posts say "Today"), where, how many spots are left when there is
  a cap, and the link. Scheduled posts and the schedule sheet's preview both
  come from here, so what the preview shows is what the place receives.

  Follow-ups are short and carry no opening line: a cancelled huddl says it
  won't go ahead; a moved one gives its new time with the old one, and the
  link.

  A new series is announced once, by its first huddl: the when line names
  the pattern ("Every Thursday at 6:00 PM") and the spots line is left out,
  since each date has its own. When that huddl is at another time than the
  pattern, the line gives the huddl's time instead: the series' dates differ.
  """

  alias Huddlz.Communities.SocialConnection.Moment

  @day_of [:morning_of, :hour_before]

  @typedoc "What a post needs to know about a huddl; a loaded huddl or a map shaped like one."
  @type huddl :: %{
          required(:title) => String.t(),
          required(:starts_at) => DateTime.t(),
          required(:time_zone) => String.t(),
          required(:event_type) => :in_person | :virtual | :hybrid,
          optional(:physical_location) => String.t() | nil,
          optional(:max_attendees) => non_neg_integer() | nil,
          optional(:rsvp_count) => non_neg_integer(),
          optional(:waitlist_count) => non_neg_integer()
        }

  @typedoc "How a series repeats; a loaded huddl template or a map shaped like one."
  @type series :: %{
          interval: pos_integer(),
          unit: :week | :month,
          starts_at_local: NaiveDateTime.t()
        }

  @type option ::
          {:moment, Moment.t() | :series | :cancelled | :moved}
          | {:previous_starts_at, DateTime.t() | nil}
          | {:previous_time_zone, String.t() | nil}
          | {:opening_line, String.t() | nil}
          | {:link, String.t()}
          | {:series, series() | nil}

  @doc "The post as one message, a line per part."
  @spec text(huddl(), [option()]) :: String.t()
  def text(huddl, opts), do: huddl |> lines(opts) |> Enum.join("\n")

  @doc """
  The post as its words and its link apart: `{body, link}`, with a nil link
  when the post carries none. A place is sent the two separately, so the
  words can be made plain text for it without touching the link.
  """
  @spec parts(huddl(), [option()]) :: {String.t(), String.t() | nil}
  def parts(huddl, opts) do
    link = opts[:link]
    lines = lines(huddl, opts)

    if is_binary(link) and List.last(lines) == link,
      do: {lines |> Enum.drop(-1) |> Enum.join("\n"), link},
      else: {Enum.join(lines, "\n"), nil}
  end

  @doc "The parts of the post in order, skipping any the huddl has no use for."
  @spec lines(huddl(), [option()]) :: [String.t()]
  def lines(huddl, opts) do
    case opts[:moment] do
      :cancelled -> ["Cancelled: #{huddl.title} on #{start_day(huddl)} won't go ahead."]
      :moved -> moved_lines(huddl, opts)
      _announcement -> announcement_lines(huddl, opts)
    end
  end

  # The old time is read where the huddl was. When the place moved to
  # another time zone, both times carry their zone so they can be told apart.
  defp moved_lines(huddl, opts) do
    was_zone = opts[:previous_time_zone] || huddl.time_zone
    zones? = was_zone != huddl.time_zone
    now = format_local(huddl.starts_at, huddl.time_zone, zones?)

    was =
      opts[:previous_starts_at] &&
        " (was #{format_local(opts[:previous_starts_at], was_zone, zones?)})"

    ["New time: #{huddl.title} is now #{now}#{was}.", opts[:link]]
  end

  defp start_day(huddl) do
    huddl.starts_at |> DateTime.shift_zone!(huddl.time_zone) |> Calendar.strftime("%a, %b %-d")
  end

  defp start_time(huddl) do
    huddl.starts_at |> DateTime.shift_zone!(huddl.time_zone) |> Calendar.strftime("%-I:%M %p")
  end

  defp format_local(at, time_zone, zone?) do
    local = DateTime.shift_zone!(at, time_zone)
    text = Calendar.strftime(local, "%a, %b %-d at %-I:%M %p")
    if zone?, do: "#{text} #{local.zone_abbr}", else: text
  end

  defp announcement_lines(huddl, opts) do
    [
      opts[:opening_line],
      huddl.title,
      when_line(huddl, opts[:moment], opts[:series]),
      where_line(huddl),
      opts[:moment] != :series && spots_line(huddl),
      opts[:link]
    ]
    |> Enum.reject(&blank?/1)
  end

  defp when_line(huddl, :series, %{interval: interval, unit: unit, starts_at_local: anchor}) do
    day = Calendar.strftime(anchor, "%A")
    first = start_day(huddl)
    time = start_time(huddl)

    pattern =
      case {interval, unit} do
        {1, :week} -> "Every #{day}"
        {2, :week} -> "Every other #{day}"
        {n, :week} -> "Every #{n} weeks on #{day}"
        {1, :month} -> "Monthly on the #{ordinal(anchor.day)}"
        {n, :month} -> "Every #{n} months on the #{ordinal(anchor.day)}"
      end

    if time == Calendar.strftime(anchor, "%-I:%M %p"),
      do: "#{pattern} at #{time}, starting #{first}",
      else: "#{pattern}, starting #{first} at #{time}"
  end

  defp when_line(huddl, moment, _series), do: when_line(huddl, moment)

  defp when_line(huddl, moment) do
    time = start_time(huddl)
    if moment in @day_of, do: "Today at #{time}", else: "#{start_day(huddl)} at #{time}"
  end

  defp where_line(%{event_type: :virtual}), do: "Online"

  defp where_line(%{event_type: :hybrid, physical_location: place}) when is_binary(place),
    do: "#{place} & online"

  defp where_line(%{physical_location: place}) when is_binary(place), do: place
  defp where_line(_huddl), do: nil

  # Anyone can join the waitlist of a full huddl, so full always says so.
  defp spots_line(%{max_attendees: cap} = huddl) when is_integer(cap) do
    case cap - count(huddl, :rsvp_count) do
      left when left <= 0 -> "Full, waitlist open"
      1 -> "1 spot left"
      left -> "#{left} spots left"
    end
  end

  defp spots_line(_huddl), do: nil

  defp count(huddl, key) do
    case Map.get(huddl, key) do
      n when is_integer(n) -> n
      _not_loaded -> 0
    end
  end

  defp ordinal(day) when day in [11, 12, 13], do: "#{day}th"

  defp ordinal(day) do
    case rem(day, 10) do
      1 -> "#{day}st"
      2 -> "#{day}nd"
      3 -> "#{day}rd"
      _ -> "#{day}th"
    end
  end

  defp blank?(false), do: true
  defp blank?(nil), do: true
  defp blank?(text) when is_binary(text), do: String.trim(text) == ""
end
