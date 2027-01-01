defmodule BrowserOutsideSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import Huddlz.Test.BrowserHelpers
  import PhoenixTest

  step "a public huddl titled {string} is coming up in St. Augustine",
       %{args: [title]} = context do
    host = generate(user(role: :user))
    group = generate(group(is_public: true, owner_id: host.id, actor: host))

    generate(
      huddl_at_location(
        group_id: group.id,
        creator_id: host.id,
        title: title,
        latitude: 29.91994,
        longitude: -81.32391
      )
    )

    context
  end

  step "I have opened Outside in a browser", context do
    Map.update!(context, :conn, &open_outside/1)
  end

  step "I have opened Outside in a browser as someone signed in", context do
    person = generate(user(role: :user))
    Map.update!(context, :conn, &(&1 |> sign_in(person) |> open_outside()))
  end

  step "I say I like Outside in a browser", context do
    Map.update!(context, :conn, fn conn ->
      conn |> click_button("Yes") |> assert_has("p", text: "Thanks for telling us.")
    end)
  end

  step "I open {string} from the list of huddlz outside", %{args: [title]} = context do
    conn =
      context.conn
      |> assert_has("p", text: "Here is everything on it.")
      |> click_link(title)

    Map.put(context, :conn, conn)
  end

  # The list shows once the page knows it can't draw the model.
  defp open_outside(conn) do
    conn
    |> visit("/outside")
    |> assert_has(".phx-connected")
    |> assert_has("p", text: "Here is everything on it.")
  end
end
