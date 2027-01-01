defmodule Huddlz.Outside.Usage do
  @moduledoc """
  Whether people prefer Outside: how many visit it, open a huddl from it and
  RSVP, next to the same figures for Discover.

  Visits count visitors per UTC day, so someone who comes back in the evening
  is one visit and someone who comes back tomorrow is two. People are those who
  were signed in, since only they can be told apart from one day to the next.
  """

  use Ash.Resource,
    otp_app: :huddlz,
    domain: Huddlz.Outside,
    authorizers: [Ash.Policy.Authorizer]

  alias Huddlz.Communities.Periods
  alias Huddlz.Outside.Character
  alias Huddlz.Outside.Visit
  alias Huddlz.Outside.Wave

  require Ash.Query

  actions do
    action :compare, :map do
      argument :period, :string, default: "90d"

      run fn input, _context ->
        {:ok, compute(Periods.parse_period(input.arguments.period))}
      end
    end
  end

  policies do
    policy action(:compare) do
      authorize_if actor_attribute_equals(:role, :admin)
    end
  end

  defp compute(period) do
    window = Periods.calendar_window(DateTime.utc_now(), Periods.spec(period))
    start = DateTime.to_date(window.start)
    previous_start = DateTime.to_date(window.previous_start)
    began = Ash.min!(Visit, :day, authorize?: false)

    {visits, previous} =
      Visit
      |> Ash.Query.filter(day >= ^previous_start)
      |> Ash.Query.select([:page, :day, :opened, :rsvped, :user_id])
      |> Ash.read!(authorize?: false)
      |> Enum.split_with(&(Date.compare(&1.day, start) != :lt))

    compared? = began && Date.compare(began, previous_start) != :gt

    %{
      measured_since: if(began && Date.compare(began, start) == :gt, do: began),
      outside: figures(visits, previous, :outside, compared?),
      discover: figures(visits, previous, :discover, compared?),
      both: both(visits),
      waves: count_since(Wave, window.start),
      characters: count_since(Character, window.start)
    }
  end

  defp figures(visits, previous, page, compared?) do
    visits = Enum.filter(visits, &(&1.page == page))
    days = visits |> days_by_person() |> Map.values()

    %{
      visits: length(visits),
      previous: if(compared?, do: Enum.count(previous, &(&1.page == page))),
      opened: Enum.count(visits, & &1.opened),
      rsvped: Enum.count(visits, & &1.rsvped),
      people: length(days),
      came_back: Enum.count(days, &(&1 > 1))
    }
  end

  # The people who know both pages, by the one they came to on more days.
  defp both(visits) do
    outside = visits |> Enum.filter(&(&1.page == :outside)) |> days_by_person()
    discover = visits |> Enum.filter(&(&1.page == :discover)) |> days_by_person()

    choices =
      for {person, days} <- outside, other = discover[person] do
        cond do
          days > other -> :outside
          days < other -> :discover
          true -> :same
        end
      end

    Map.merge(%{outside: 0, discover: 0, same: 0}, Enum.frequencies(choices))
  end

  defp days_by_person(visits),
    do: visits |> Enum.filter(& &1.user_id) |> Enum.frequencies_by(& &1.user_id)

  defp count_since(resource, start) do
    resource
    |> Ash.Query.filter(inserted_at >= ^start)
    |> Ash.count!(authorize?: false)
  end
end
