defmodule AdminWatchSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import PhoenixTest

  require Ash.Query

  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.Group

  @panel "#watch"

  step "{string} is watching {string}", %{args: [email, group_name]} = context do
    Communities.watch_group!(find_group(group_name).id, actor: find_user(email))
    context
  end

  step "{string} joins {string} after watching it", %{args: [email, group_name]} = context do
    Communities.join_group!(find_group(group_name).id, actor: find_user(email))
    context
  end

  step "{string} RSVPs to a huddl of {string} after watching it",
       %{args: [email, group_name]} = context do
    group = find_group(group_name)

    [group_id: group.id, creator_id: group.owner_id, is_private: false]
    |> huddl()
    |> generate()
    |> Communities.rsvp_huddl!(actor: find_user(email))

    context
  end

  step "{string} opened the Neighborhood watch {int} days ago",
       %{args: [email, days]} = context do
    day = Date.add(Date.utc_today(), -days)
    Communities.record_watch_day!(day, actor: find_user(email))
    context
  end

  step "the Watch panel shows {int} for {string}", %{args: [count, label]} = context do
    assert_has(context.session, "#{@panel} output[aria-label=\"#{label}\"]",
      text: "#{count}",
      exact: true
    )

    context
  end

  step "the Watch panel says {string}", %{args: [text]} = context do
    assert_has(context.session, @panel, text: text)
    context
  end

  step "the Watch panel does not say {string}", %{args: [text]} = context do
    refute_has(context.session, @panel, text: text)
    context
  end

  defp find_user(email) do
    User |> Ash.Query.filter(email == ^email) |> Ash.read_one!(authorize?: false)
  end

  defp find_group(name) do
    Group |> Ash.Query.filter(name == ^name) |> Ash.read_one!(authorize?: false)
  end
end
