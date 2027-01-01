defmodule Huddlz.Accounts.StickersTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Accounts
  alias Huddlz.Accounts.Sticker
  alias Huddlz.Accounts.Stickers
  alias Huddlz.Accounts.Stickers.Ladder
  alias Huddlz.Accounts.Stickers.Words
  alias Huddlz.Communities.HuddlAttendee

  describe "earned/1" do
    test "a sticker is earned the moment its count is reached" do
      [first, second, third, fourth, fifth] = times = nights(~D[2020-03-01], 5, 1)

      assert [%{number: 1, earned_at: ^first}, %{number: 5, earned_at: ^fifth}] =
               Stickers.earned(%{{:huddlz, nil} => times})

      assert Stickers.earned(%{{:places, nil} => [first, second]}) == []
      assert [_, %{number: 3}] = Stickers.earned(%{{:groups, nil} => [second, third, fourth]})
    end

    test "someone out every night for 20 years never waits more than 100 nights for a new one" do
      assert longest_wait(nights(~D[2027-01-01], 20 * 365, 1)) <= 100
    end

    test "someone out once a month for 20 years never waits more than a year" do
      assert longest_wait(nights(~D[2027-01-01], 20 * 12, 30)) <= 366
    end
  end

  test "every sticker has its own name and line, however far up its ladder" do
    for measure <- Ladder.measures(),
        stickers = measure |> Ladder.rungs() |> Enum.take(40) |> Enum.map(&a(measure, &1)),
        words <- [&Words.name/1, &Words.line/1] do
      said = Enum.map(stickers, words)
      assert said == Enum.uniq(said)
    end
  end

  test "the yearly ladder starts over, and the others go on" do
    now = DateTime.utc_now()
    moments = %{{:huddlz_in_year, 2026} => List.duplicate(now, 14), {:huddlz, nil} => [now]}

    assert %{number: 52, count: 14} = Stickers.next(:huddlz_in_year, 2026, moments, [])
    assert %{number: 12, count: 0} = Stickers.next(:huddlz_in_year, 2027, moments, [])
    assert %{number: 5, count: 1} = Stickers.next(:huddlz, nil, moments, [])
    assert Stickers.next(:one_day, nil, %{{:one_day, nil} => List.duplicate(now, 5)}, []) == nil
  end

  test "a sticker kept from a group they left isn't offered again" do
    assert %{number: 3} = Stickers.next(:groups, nil, %{}, [a(:groups, 1)])
  end

  describe "award/2" do
    test "gives each sticker once" do
      user = generate(user())
      moments = Stickers.moments(user)

      assert [%{measure: :class}] = Stickers.award(user, moments)
      assert Stickers.award(user, moments) == []
      assert [%{measure: :class}] = Accounts.list_stickers!(actor: user)
    end

    test "counts huddlz and groups that have closed since" do
      owner = generate(user())
      guest = generate(user())
      group = generate(group(owner_id: owner.id, actor: owner))
      generate(group_member(group_id: group.id, user_id: guest.id, actor: owner))
      huddl = generate(past_huddl(group_id: group.id, creator_id: owner.id))
      Ash.Seed.seed!(HuddlAttendee, %{huddl_id: huddl.id, user_id: guest.id})
      Huddlz.Communities.archive_group!(group, actor: owner)

      assert %{{:started, nil} => [_], {:organized, nil} => [_]} = Stickers.moments(owner)
      assert %{{:huddlz, nil} => [_], {:groups, nil} => [_]} = Stickers.moments(guest)
    end

    test "taking a group over counts from when they joined it" do
      [founder, heir] = generate_many(user(), 2)
      group = generate(group(owner_id: founder.id, actor: founder))
      Ash.Seed.update!(group, %{created_at: ~U[2020-01-01 00:00:00.000000Z]})
      member = generate(group_member(group_id: group.id, user_id: heir.id, actor: founder))
      Huddlz.Communities.transfer_group_ownership!(group, heir.id, actor: founder)

      assert Stickers.moments(heir)[{:started, nil}] == [member.created_at]
      assert Stickers.moments(founder)[{:started, nil}] == []
    end

    test "places are where the huddlz were, whichever group held them" do
      owner = generate(user())
      guest = generate(user())
      group = generate(group(owner_id: owner.id, actor: owner))

      for place <- ["1 Pier Rd", "2 Park Ave", "1 Pier Rd"] do
        huddl =
          generate(past_huddl(group_id: group.id, creator_id: owner.id, physical_location: place))

        Ash.Seed.seed!(HuddlAttendee, %{huddl_id: huddl.id, user_id: guest.id})
      end

      assert %{{:places, nil} => [_, _]} = Stickers.moments(guest)
    end

    test "moving doesn't change the year they joined" do
      user = generate(user(inserted_at: ~U[2027-01-01 06:00:00.000000Z]))
      moved = %{user | home_time_zone: "America/Los_Angeles"}

      for person <- [user, moved], do: Stickers.award(person, Stickers.moments(person))

      assert [%{year: 2027}] =
               [actor: user] |> Accounts.list_stickers!() |> Enum.filter(&(&1.measure == :class))
    end

    test "a year on huddlz ends on the day they joined, where they live" do
      user =
        generate(
          user(
            inserted_at: ~U[2024-03-10 04:30:00.000000Z],
            home_time_zone: "America/New_York"
          )
        )

      assert %{{:years, nil} => [first | _]} = Stickers.moments(user)
      assert DateTime.to_date(first) == ~D[2025-03-09]
    end

    test "only the first guest to RSVP was first" do
      owner = generate(user())
      [quick, slow] = generate_many(user(), 2)
      group = generate(group(owner_id: owner.id, actor: owner))
      huddl = generate(past_huddl(group_id: group.id, creator_id: owner.id))

      for {person, minutes_ago} <- [{owner, 30}, {quick, 20}, {slow, 10}] do
        Ash.Seed.seed!(HuddlAttendee, %{
          huddl_id: huddl.id,
          user_id: person.id,
          rsvped_at: DateTime.add(huddl.starts_at, -minutes_ago, :minute)
        })
      end

      assert %{{:first_in, nil} => [_]} = Stickers.moments(quick)
      assert %{{:first_in, nil} => []} = Stickers.moments(slow)
      assert %{{:first_in, nil} => []} = Stickers.moments(owner)
    end
  end

  test "nobody reads another person's stickers, or gives one out" do
    [mine, theirs] = generate_many(user(), 2)
    [sticker] = Stickers.award(theirs, Stickers.moments(theirs))

    assert Accounts.list_stickers!(actor: mine) == []
    assert Accounts.list_stickers!(actor: nil) == []

    given = %{user_id: mine.id, measure: :huddlz, number: 1000, earned_at: DateTime.utc_now()}
    assert {:error, %Ash.Error.Forbidden{}} = Accounts.award_sticker(given, actor: mine)
    assert {:error, %Ash.Error.Forbidden{}} = Ash.destroy(sticker, actor: theirs)
  end

  test "deleting an account deletes its stickers" do
    user = generate(user_with_password())
    [sticker] = Stickers.award(user, Stickers.moments(user))
    Accounts.delete_account!(user, "Password123!", actor: user)

    assert {:error, _} = Ash.get(Sticker, sticker.id, authorize?: false)
  end

  defp a(measure, number), do: %{measure: measure, number: number, year: nil}

  defp nights(first, count, apart) do
    for night <- 0..(count - 1),
        do: DateTime.new!(Date.add(first, night * apart), ~T[23:00:00])
  end

  # The most days between two new stickers, counting only time and huddlz.
  defp longest_wait(huddlz) do
    joined = hd(huddlz)
    last = List.last(huddlz)

    %{
      {:huddlz, nil} => huddlz,
      {:years, nil} =>
        for(year <- 1..19, at = DateTime.shift(joined, year: year), at < last, do: at)
    }
    |> Map.merge(Enum.group_by(huddlz, &{:huddlz_in_year, &1.year}))
    |> Stickers.earned()
    |> Enum.map(&DateTime.to_date(&1.earned_at))
    |> Enum.sort(Date)
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [from, to] -> Date.diff(to, from) end)
    |> Enum.max()
  end
end
