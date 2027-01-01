defmodule WatchGroupsSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import PhoenixTest

  require Ash.Query

  alias Huddlz.Communities
  alias Huddlz.Communities.{Group, Huddl}
  alias HuddlzWeb.HuddlSchedule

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

  step "my watch on {string} says it meets next for {string} with {int} going",
       %{args: [group_name, title, going]} = context do
    huddl = Huddl |> Ash.Query.filter(title == ^title) |> Ash.read_one!(authorize?: false)

    for text <- ["Next:", title, "on #{HuddlSchedule.short_date(huddl)} · #{going} going"] do
      assert_has(context.session, card(group_name), text: text)
    end

    context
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
