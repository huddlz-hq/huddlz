defmodule BrowserOutsideSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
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
    Map.update!(context, :conn, &(&1 |> visit("/outside") |> assert_has(".phx-connected")))
  end

  step "I open {string} from the list of huddlz outside", %{args: [title]} = context do
    conn =
      context.conn
      |> assert_has("p", text: "Here is everything on it.")
      |> click_link(title)

    Map.put(context, :conn, conn)
  end
end
