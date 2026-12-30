defmodule BrowserOrganizerUpdatesSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import Huddlz.Test.BrowserHelpers
  import Huddlz.Test.Helpers.RulesCheck
  import PhoenixTest
  import PhoenixTest.Playwright, only: [press: 3, type: 3]

  @words "The side door is open."

  step "I haven't agreed to have my words checked, and have my huddl open in a browser",
       context do
    # The page's words are read in a process of the server's, not of the test's.
    Req.Test.set_req_test_to_shared()
    ExUnit.Callbacks.on_exit(&Req.Test.set_req_test_to_private/0)
    check_says("fine")

    open_huddl(context, generate(user()))
  end

  step "I agree to have them checked", context do
    conn =
      context.conn
      |> click_button("Write an update")
      |> assert_has("#decline-rules-check")
      |> press("#agree-to-rules-check", "Enter")

    Map.put(context, :conn, conn)
  end

  step "I can start typing my update", context do
    conn = context.conn |> assert_has("textarea:focus") |> type("textarea:focus", @words)
    Map.put(context, :conn, conn)
  end

  step "I send it", context do
    Map.put(context, :conn, click_button(context.conn, "Post update"))
  end

  step "the update is on the huddl's page", context do
    assert_has(context.conn, "li", text: @words)
    context
  end

  step "there's nothing left to send", context do
    assert_has(context.conn, "textarea", label: "Your update", value: "")
    context
  end

  step "I'm writing an update on a huddl's page in my browser", context do
    context = open_huddl(context, agreed(generate(user())))
    Map.put(context, :conn, fill_in(context.conn, "Your update", with: @words))
  end

  step "what I was writing is still there", context do
    assert_has(context.conn, "textarea", label: "Your update", value: @words)
    context
  end

  defp open_huddl(context, owner) do
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    huddl = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))

    conn =
      context.conn
      |> sign_in(owner)
      |> visit("/groups/#{group.slug}/huddlz/#{huddl.id}")
      |> assert_has("body .phx-connected")

    Map.put(context, :conn, conn)
  end
end
