defmodule StickersSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Huddlz.Generator
  import PhoenixTest

  require Ash.Query

  alias Huddlz.Accounts.Stickers.HandOut
  alias Huddlz.Communities.{Group, HuddlAttendee}

  step "I RSVPd to {int} huddlz of {string} that are over",
       %{args: [count, group_name]} = context do
    for days_ago <- 1..count, do: went!(context, group_name, starts_at: days_from_now(-days_ago))
    context
  end

  step "I RSVPd to {int} huddlz of {string} on the same day",
       %{args: [count, group_name]} = context do
    morning = DateTime.new!(Date.add(Date.utc_today(), -3), ~T[13:00:00])

    for hour <- 1..count,
        do: went!(context, group_name, starts_at: DateTime.add(morning, hour, :hour))

    context
  end

  step "I RSVPd to a huddl of {string} that is still to come",
       %{args: [group_name]} = context do
    Map.put(context, :coming_huddl, went!(context, group_name, starts_at: days_from_now(1)))
  end

  step "that huddl is over", context do
    Ash.Seed.update!(context.coming_huddl, %{
      starts_at: days_from_now(-1),
      ends_at: DateTime.add(days_from_now(-1), 1, :hour)
    })

    context
  end

  step "I RSVPd to a huddl of {string} that was cancelled", %{args: [group_name]} = context do
    went!(context, group_name, starts_at: days_from_now(-2), cancelled: true)
    context
  end

  step "I was on the waitlist of a huddl of {string} that is over",
       %{args: [group_name]} = context do
    huddl = held!(find_group(group_name), starts_at: days_from_now(-2))

    Ash.Seed.seed!(HuddlAttendee, %{
      huddl_id: huddl.id,
      user_id: context.current_user.id,
      waitlisted_at: days_from_now(-3)
    })

    context
  end

  step "I joined huddlz {int} years ago", %{args: [years]} = context do
    Ash.Seed.update!(context.current_user, %{
      inserted_at: DateTime.shift(DateTime.utc_now(), year: -years, day: -1)
    })

    context
  end

  step "I organize a group that has held {int} huddlz", %{args: [count]} = context do
    me = context.current_user
    group = generate(group(owner_id: me.id, actor: me))

    for days_ago <- 1..count, do: held!(group, starts_at: days_from_now(-days_ago))
    context
  end

  step "the day's stickers are handed out", context do
    assert :ok = HandOut.perform(%Oban.Job{})
    context
  end

  step "no sticker email is on its way", context do
    jobs = Huddlz.Repo.all(Oban.Job)
    assert Enum.filter(jobs, &(&1.args["trigger"] == "sticker_earned")) == []
    context
  end

  step "I have the sticker for joining this year", context do
    year = DateTime.now!("America/New_York").year
    assert_has(context.session, earned(), text: "Class of #{year}")
    context
  end

  step "I have the sticker {string}", %{args: [name]} = context do
    assert_has(context.session, earned(), text: name)
    context
  end

  step "the sticker {string} is next", %{args: [name]} = context do
    assert_has(context.session, ahead(), text: name)
    context
  end

  step "the sticker {string} is next, at {string}", %{args: [name, progress]} = context do
    assert_has(context.session, ahead(), text: name)
    assert_has(context.session, ahead(), text: progress)
    context
  end

  defp earned, do: "#stickers li[data-earned]"
  defp ahead, do: "#stickers li:not([data-earned])"

  defp went!(context, group_name, opts) do
    group_name |> find_group() |> held!(opts) |> tap(&attended!(&1, context.current_user))
  end

  defp held!(group, opts) do
    generate(
      past_huddl(
        [
          group_id: group.id,
          creator_id: group.owner_id,
          ends_at: DateTime.add(opts[:starts_at], 1, :hour)
        ] ++ opts
      )
    )
  end

  defp days_from_now(days), do: DateTime.add(DateTime.utc_now(), days, :day)

  defp find_group(name),
    do: Group |> Ash.Query.filter(name == ^name) |> Ash.read_one!(authorize?: false)
end
