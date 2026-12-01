defmodule OpenPagesFollowAccessSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import PhoenixTest

  # An open page follows a change of access on its own, a moment after the
  # change. Waiting lets these steps follow it wherever it goes.
  @wait 1_000

  step "I have the new huddl form for {string} open", %{args: [group_name]} = context do
    open_page(context, "/groups/#{group(context, group_name).slug}/huddlz/new")
  end

  step "I have the saved locations of {string} open", %{args: [group_name]} = context do
    open_page(context, "/groups/#{group(context, group_name).slug}/locations")
  end

  step "{string} has the saved location {string} at {string}",
       %{args: [group_name, name, address]} = context do
    group = group(context, group_name)
    owner = Enum.find(context.users, &(&1.id == group.owner_id))

    generate(group_location(group_id: group.id, actor: owner, name: name, address: address))

    context
  end

  step "the page I have open says {string}", %{args: [text]} = context do
    session = assert_has(context.session, "*", text: text, timeout: @wait)
    Map.merge(context, %{session: session, conn: session})
  end

  step "the page I have open no longer lists {string}", %{args: [text]} = context do
    session = refute_has(context.session, "*", text: text, timeout: @wait)
    Map.merge(context, %{session: session, conn: session})
  end

  step "the page I have open offers the admin area", context do
    session = assert_has(context.session, "a[href='/admin']", timeout: @wait)
    Map.merge(context, %{session: session, conn: session})
  end

  step "the page I have open is still my profile", context do
    session =
      context.session
      |> assert_path("/profile", timeout: @wait)
      |> assert_has("h1", text: "Profile")

    Map.merge(context, %{session: session, conn: session})
  end

  step "the page open on the other device asks them to sign in", context do
    device = assert_path(context.other_device, "/sign-in", timeout: @wait)
    Map.put(context, :other_device, device)
  end

  defp open_page(context, path) do
    session = visit(context.session, path)
    Map.merge(context, %{session: session, conn: session})
  end

  defp group(context, name), do: Enum.find(context.groups, &(to_string(&1.name) == name))
end
