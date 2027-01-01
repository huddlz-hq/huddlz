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

  step "I start a huddl called {string}", %{args: [title]} = context do
    fill_in_open_page(context, "Title", title)
  end

  step "the huddl I am writing is still called {string}", %{args: [title]} = context do
    assert_still_filled_in(context, "Title", title)
  end

  step "I start changing my display name to {string}", %{args: [name]} = context do
    fill_in_open_page(context, "Display name", name)
  end

  step "the display name I am changing is still {string}", %{args: [name]} = context do
    assert_still_filled_in(context, "Display name", name)
  end

  defp fill_in_open_page(context, label, value) do
    session = fill_in(context.session, label, with: value, exact: false)
    Map.merge(context, %{session: session, conn: session})
  end

  defp assert_still_filled_in(context, label, value) do
    assert_has(context.session, "input", label: label, value: value, exact: false)
    context
  end

  defp open_page(context, path) do
    session = visit(context.session, path)
    Map.merge(context, %{session: session, conn: session})
  end

  defp group(context, name), do: Enum.find(context.groups, &(to_string(&1.name) == name))
end
