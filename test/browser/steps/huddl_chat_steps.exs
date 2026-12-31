defmodule BrowserHuddlChatSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import Huddlz.Test.BrowserHelpers
  import Huddlz.Test.Helpers.RulesCheck
  import PhoenixTest

  alias Huddlz.Communities
  alias Huddlz.Communities.HuddlMessage

  @question "Is there parking?"
  @answer "Yes, behind the hall."

  step "someone wrote in my huddl's chat while I was away", context do
    # The page's words are read in a process of the server's, not of the test's.
    Req.Test.set_req_test_to_shared()
    ExUnit.Callbacks.on_exit(&Req.Test.set_req_test_to_private/0)
    check_says("fine")

    me = agreed(generate(user()))
    group = generate(group(owner_id: me.id, is_public: true, actor: me))
    huddl = generate(huddl(group_id: group.id, creator_id: me.id, actor: me))
    member = agreed(generate(user()))

    # Long enough for the page to scroll all the way to where the chat starts.
    for _ <- 1..20 do
      Ash.Seed.seed!(HuddlMessage, %{huddl_id: huddl.id, author_id: member.id, body: "Hello!"})
    end

    Communities.send_huddl_message!(huddl.id, @question, actor: member)

    Map.put(context, :conn, sign_in(context.conn, me))
  end

  step "I open the news about it in my browser", context do
    conn =
      context.conn
      |> visit("/notifications")
      |> assert_has("body .phx-connected")
      |> click_link("chat")
      |> assert_has("li", text: @question)

    Map.put(context, :conn, conn)
  end

  step "the chat is in view", context do
    assert_browser(context.conn, """
    (() => {
      const title = document.getElementById("huddl-chat-title")
      const {x, y} = title.getBoundingClientRect()
      return document.elementFromPoint(x + 1, y + 1) === title
    })()
    """)

    context
  end

  step "I send an answer", context do
    conn =
      context.conn
      |> fill_in("Your message", with: @answer)
      |> click_button("#send-message", "Send")

    Map.put(context, :conn, conn)
  end

  step "the answer is in the chat", context do
    assert_has(context.conn, "li", text: @answer)
    context
  end

  step "the box for my message is empty", context do
    assert_has(context.conn, "textarea", label: "Your message", value: "")
    context
  end
end
