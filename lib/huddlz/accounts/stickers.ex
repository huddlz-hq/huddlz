defmodule Huddlz.Accounts.Stickers do
  @moduledoc """
  Works out which stickers a person has earned, from what huddlz already
  keeps, and gives them the ones they don't have yet.

  Everything countable is a list of the moments the count went up, oldest
  first. The moment that reaches a rung of its `Ladder` is when that sticker
  was earned, so stickers for huddlz long past carry their real dates.

  A huddl counts once it is over, for everyone with an RSVP. Nobody checks who
  came (ADR-0003), so it is on their honor.
  """

  alias Huddlz.Accounts
  alias Huddlz.Accounts.Stickers.Ladder
  alias Huddlz.Accounts.User
  alias Huddlz.Communities.GroupActivity
  alias Huddlz.Communities.GroupMember
  alias Huddlz.Communities.Huddl
  alias Huddlz.TimeZone

  require Ash.Query

  @type moments :: %{{measure :: atom(), year :: integer() | nil} => [DateTime.t()]}

  @doc "Gives `user` every sticker their `moments` have earned. Returns the new ones."
  @spec award(User.t(), moments()) :: [Accounts.Sticker.t()]
  def award(%User{} = user, moments) do
    moments
    |> earned()
    |> Enum.map(&Map.put(&1, :user_id, user.id))
    |> Accounts.award_sticker!(
      authorize?: false,
      bulk_options: [return_records?: true, transaction: :all]
    )
    |> Map.fetch!(:records)
  end

  @doc "The stickers a set of moments earns, each with the moment that earned it."
  @spec earned(moments()) :: [map()]
  def earned(moments) do
    for {{measure, year}, times} <- moments,
        count = length(times),
        number <- measure |> Ladder.rungs() |> Enum.take_while(&(&1 <= count)) do
      %{measure: measure, year: year, number: number, earned_at: Enum.at(times, number - 1)}
    end
  end

  @doc """
  The next sticker of a kind that isn't among those `held`, with the `count` so
  far. Nil once a ladder that ends has been climbed.
  """
  @spec next(atom(), integer() | nil, moments(), [Accounts.Sticker.t()]) :: map() | nil
  def next(measure, year, moments, held) do
    count = moments |> Map.get({measure, year}, []) |> length()
    had = for %{measure: ^measure, year: ^year, number: number} <- held, do: number

    case measure |> Ladder.rungs() |> Enum.find(&(&1 > count and &1 not in had)) do
      nil -> nil
      number -> %{measure: measure, year: year, number: number, count: count}
    end
  end

  @doc "When `user` has been on huddlz for a number of years, by the calendar where they live."
  @spec anniversary(User.t(), pos_integer()) :: DateTime.t()
  def anniversary(%User{} = user, years) do
    zone = TimeZone.canonical_or_eastern(user.home_time_zone)

    user.inserted_at
    |> DateTime.shift_zone!(zone)
    |> DateTime.to_date()
    |> Date.shift(year: years)
    |> DateTime.new!(~T[12:00:00], zone)
  end

  @doc "When each thing that stickers count happened to `user`, oldest first."
  @spec moments(User.t()) :: moments()
  def moments(%User{} = user) do
    organized = ended_huddlz(:organized, user)

    user
    |> huddlz_moments()
    |> Map.merge(%{
      {:class, class_of(user)} => [user.inserted_at],
      {:years, nil} => anniversaries(user),
      {:groups, nil} => times(GroupMember, :created_at, user_id: user.id, role: [not_eq: :owner]),
      # An owner's membership starts when they start the group, or when they
      # joined the one they later took over.
      {:started, nil} => times(GroupMember, :created_at, user_id: user.id, role: :owner),
      {:organized, nil} => Enum.map(organized, & &1.ends_at),
      {:full_house, nil} => for(%{at_capacity: true} = huddl <- organized, do: huddl.ends_at),
      {:off_the_bench, nil} =>
        times(GroupActivity, :occurred_at, user_id: user.id, kind: :promoted)
    })
  end

  defp huddlz_moments(user) do
    huddlz = ended_huddlz(:went, user)
    in_person = Enum.reject(huddlz, &(&1.event_type == :virtual))

    yearly = Enum.group_by(huddlz, &{:huddlz_in_year, local_date(&1).year}, & &1.ends_at)

    Map.merge(yearly, %{
      {:huddlz, nil} => Enum.map(huddlz, & &1.ends_at),
      {:one_day, nil} => most_in_one(huddlz, &local_date/1),
      {:one_group, nil} => most_in_one(huddlz, & &1.group_id),
      {:places, nil} =>
        in_person |> Enum.uniq_by(& &1.physical_location) |> Enum.map(& &1.ends_at),
      {:online, nil} => for(%{event_type: :virtual} = huddl <- huddlz, do: huddl.ends_at),
      {:first_in, nil} => for(huddl <- huddlz, huddl.first_guest_id == user.id, do: huddl.ends_at)
    })
  end

  # Everyone's year turns in the same zone, or moving could make them join twice.
  defp class_of(user),
    do: DateTime.shift_zone!(user.inserted_at, TimeZone.canonical_or_eastern(nil)).year

  defp anniversaries(user) do
    1
    |> Stream.iterate(&(&1 + 1))
    |> Stream.map(&anniversary(user, &1))
    |> Enum.take_while(&DateTime.before?(&1, DateTime.utc_now()))
  end

  # When any one day (or group) first held one huddl, two, three, and so on.
  defp most_in_one(huddlz, bucket) do
    {counted, _counts} =
      Enum.map_reduce(huddlz, %{}, fn huddl, counts ->
        counts = Map.update(counts, bucket.(huddl), 1, &(&1 + 1))
        {{counts[bucket.(huddl)], huddl.ends_at}, counts}
      end)

    counted |> Enum.uniq_by(fn {count, _at} -> count end) |> Enum.map(fn {_count, at} -> at end)
  end

  defp local_date(huddl),
    do: huddl.starts_at |> DateTime.shift_zone!(huddl.time_zone) |> DateTime.to_date()

  # The lifecycle read leaves nothing out: a huddl of a group they've left, or
  # one that has closed since, still happened.
  defp ended_huddlz(part, user) do
    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(ended)
    |> played(part, user.id)
    |> Ash.Query.select([
      :starts_at,
      :ends_at,
      :time_zone,
      :event_type,
      :physical_location,
      :group_id
    ])
    |> Ash.Query.sort(ends_at: :asc, id: :asc)
    |> Ash.read!(authorize?: false)
  end

  defp played(query, :went, user_id) do
    query
    |> Ash.Query.filter(exists(attendees, user_id == ^user_id and is_nil(waitlisted_at)))
    |> Ash.Query.load(:first_guest_id)
  end

  defp played(query, :organized, user_id) do
    query |> Ash.Query.filter(creator_id == ^user_id) |> Ash.Query.load(:at_capacity)
  end

  defp times(query, field, filter) do
    query
    |> Ash.Query.do_filter(filter)
    |> Ash.Query.select([field])
    |> Ash.Query.sort([{field, :asc}])
    |> Ash.read!(authorize?: false)
    |> Enum.map(&Map.fetch!(&1, field))
  end
end
