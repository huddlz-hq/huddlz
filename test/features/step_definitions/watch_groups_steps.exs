defmodule WatchGroupsSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import PhoenixTest

  require Ash.Query

  alias Huddlz.Communities
  alias Huddlz.Communities.{Group, Huddl}
  alias HuddlzWeb.HuddlSchedule

  @neighborhood "#neighborhood"

  step "{string} has held a huddl with {int} RSVPs in each of the last {int} weeks",
       %{args: [group_name, rsvps, weeks]} = context do
    group = find_group(group_name)
    people = for _ <- 1..rsvps//1, do: generate(user(role: :user))

    for week <- 1..weeks//1 do
      huddl = hold_huddl(group, week * 7 - 3)
      Enum.each(people, &attended!(huddl, &1))
    end

    context
  end

  step "{string} last held a huddl {int} weeks ago", %{args: [group_name, weeks]} = context do
    group_name |> find_group() |> hold_huddl(weeks * 7)
    context
  end

  step "{string} started a year ago", %{args: [group_name]} = context do
    group_name
    |> find_group()
    |> Ash.Seed.update!(%{created_at: DateTime.add(DateTime.utc_now(), -365, :day)})

    context
  end

  step "I am watching {string}", %{args: [group_name]} = context do
    Communities.watch_group!(find_group(group_name).id, actor: context.current_user)
    context
  end

  step "my watch on {string} says {string}", %{args: [group_name, text]} = context do
    assert_has(context.session, card(group_name), text: text)
    context
  end

  step "my watch on {string} says it meets for {string} with {int} going",
       %{args: [group_name, title, going]} = context do
    huddl = Huddl |> Ash.Query.filter(title == ^title) |> Ash.read_one!(authorize?: false)

    for text <- [title, "#{HuddlSchedule.short_date(huddl)} at", "· #{going} going"] do
      assert_has(context.session, card(group_name), text: text)
    end

    context
  end

  step "{string} has {string} planned {int} days from now",
       %{args: [group_name, title, days]} = context do
    plan_huddl(find_group(group_name), title, days)
    context
  end

  step "an upcoming huddl {string} is published in {string}",
       %{args: [title, group_name]} = context do
    plan_huddl(find_group(group_name), title, 3)
    context
  end

  step "my home location is {string}", %{args: [place]} = context do
    Huddlz.Accounts.update_home_location!(
      context.current_user,
      place,
      30.27,
      -97.74,
      "America/Chicago",
      actor: context.current_user
    )

    context
  end

  step "my home location is near {string}", %{args: [group_name]} = context do
    group = find_group(group_name)

    Huddlz.Accounts.update_home_location!(
      context.current_user,
      "Saint Augustine, FL, USA",
      group.latitude,
      group.longitude,
      group.time_zone,
      actor: context.current_user
    )

    context
  end

  step "I watch {string} from my neighborhood", %{args: [group_name]} = context do
    session = click_button(context.session, "#house-#{find_group(group_name).id} button", "Watch")
    Map.merge(context, %{session: session, conn: session})
  end

  step "I pick the day {int} days from now in my neighborhood", %{args: [days]} = context do
    day = "America/New_York" |> DateTime.now!() |> DateTime.to_date() |> Date.add(days)

    session =
      click_button(
        context.session,
        "#{@neighborhood} button",
        Calendar.strftime(day, "%a, %b %-d")
      )

    Map.merge(context, %{session: session, conn: session})
  end

  step "my neighborhood says {string}", %{args: [text]} = context do
    assert_has(context.session, @neighborhood, text: text)
    context
  end

  step "the first house in my neighborhood is {string}", %{args: [group_name]} = context do
    assert_has(context.session, "#{@neighborhood} .lot:first-child", text: group_name)
    context
  end

  step "{string} is not in my list", %{args: [group_name]} = context do
    refute_has(context.session, card(group_name))
    context
  end

  step "I am not watching any groups", context do
    refute_has(context.session, "#watches article")
    context
  end

  # Noon where the group is, so the day is the same whenever the test runs.
  defp plan_huddl(group, title, days) do
    day = group.time_zone |> DateTime.now!() |> DateTime.to_date() |> Date.add(days)

    generate(
      huddl(
        title: title,
        group_id: group.id,
        creator_id: group.owner_id,
        is_private: false,
        event_type: :virtual,
        virtual_link: "https://meet.example.com/#{System.unique_integer([:positive])}",
        date: day,
        start_time: ~T[12:00:00],
        duration_minutes: 60
      )
    )
  end

  defp hold_huddl(group, days_ago) do
    starts_at = DateTime.add(DateTime.utc_now(), -days_ago, :day)

    generate(
      past_huddl(
        group_id: group.id,
        creator_id: group.owner_id,
        starts_at: starts_at,
        ends_at: DateTime.add(starts_at, 1, :hour)
      )
    )
  end

  defp card(group_name), do: "#watching-#{find_group(group_name).id}"

  defp find_group(name) do
    Group |> Ash.Query.filter(name == ^name) |> Ash.read_one!(authorize?: false)
  end
end
