defmodule LiveGroupPagesSteps do
  @moduledoc "What other people do to a group while someone has one of its pages open."
  use Cucumber.StepDefinition

  import ExUnit.Assertions, only: [assert_raise: 2]
  import Huddlz.Generator
  import PhoenixTest

  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.Group

  require Ash.Query

  @wait 1_000

  step "the owner publishes {string} in {string}", %{args: [title, group_name]} = context do
    group = find_group(group_name)
    huddl = generate(huddl(title: title, group_id: group.id, actor: owner_of(group)))
    Map.update(context, :huddls, [huddl], &[huddl | &1])
  end

  step "the owner publishes {string} in {string} for {int} weeks",
       %{args: [title, group_name, weeks]} = context do
    group = find_group(group_name)
    first = Date.add(eastern_today(), 3)

    generate(
      huddl(
        title: title,
        group_id: group.id,
        actor: owner_of(group),
        date: first,
        is_recurring: true,
        frequency: "weekly",
        repeat_until: Date.add(first, 7 * (weeks - 1))
      )
    )

    context
  end

  step "the later dates of the series are ready", context do
    Oban.drain_queue(queue: :default)
    context
  end

  step "the page I have open lists {int} {string}", %{args: [count, title]} = context do
    session = assert_has(context.session, "h3", text: title, count: count, timeout: @wait)
    Map.merge(context, %{session: session, conn: session})
  end

  step "I open {string} from the groups I organize", %{args: [name]} = context do
    session = within(context.session, ".sb-orgs", &click_link(&1, name))
    Map.merge(context, %{session: session, conn: session})
  end

  step "{string} is happening now in {string}", %{args: [title, group_name]} = context do
    now = DateTime.utc_now()

    generate(
      past_huddl(
        title: title,
        group_id: find_group(group_name).id,
        starts_at: DateTime.add(now, -1, :hour),
        ends_at: DateTime.add(now, 1, :hour)
      )
    )

    context
  end

  step "the owner deletes {string}", %{args: [title]} = context do
    huddl = find_huddl(context, title)
    Communities.destroy_huddl!(huddl, actor: Ash.get!(User, huddl.creator_id, authorize?: false))
    context
  end

  step "the owner renames the group {string} to {string}", %{args: [name, new_name]} = context do
    group = find_group(name)
    changes = %{name: new_name, slug: Slug.slugify(new_name)}

    group
    |> Ash.Changeset.for_update(:update_details, changes, actor: owner_of(group))
    |> Ash.update!()

    context
  end

  step "the owner archives the group {string}", %{args: [name]} = context do
    group = find_group(name)
    Communities.archive_group!(group, actor: owner_of(group))
    context
  end

  step "{string} starts the group {string} in another session",
       %{args: [email, name]} = context do
    owner = Huddlz.Accounts.get_by_email!(email, authorize?: false)
    generate(group(name: name, owner_id: owner.id, is_public: true, actor: owner))
    context
  end

  step "someone joins {string}", %{args: [name]} = context do
    Communities.join_group!(find_group(name).id, actor: generate(user()))
    context
  end

  step "I have the page of {string} open", %{args: [title]} = context do
    huddl = find_huddl(context, title)
    group = Ash.get!(Group, huddl.group_id, authorize?: false)

    session = visit(context[:session] || context.conn, "/groups/#{group.slug}/huddlz/#{huddl.id}")

    Map.merge(context, %{session: session, conn: session})
  end

  step "the page I have open is at {string}", %{args: [path]} = context do
    session = assert_path(context.session, path, timeout: @wait)
    Map.merge(context, %{session: session, conn: session})
  end

  # It visits its own address again, and nothing is there any more.
  step "the page I have open is gone", context do
    assert_raise HuddlzWeb.NotFoundError, fn ->
      assert_has(context.session, "h1", text: "Not found", timeout: @wait)
    end

    context
  end

  defp find_group(name),
    do: Group |> Ash.Query.filter(name == ^name) |> Ash.read_one!(authorize?: false)

  defp find_huddl(context, title), do: Enum.find(context.huddls, &(to_string(&1.title) == title))

  defp owner_of(group), do: Ash.get!(User, group.owner_id, authorize?: false)
end
