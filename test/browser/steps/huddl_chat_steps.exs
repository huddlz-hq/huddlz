defmodule BrowserHuddlChatSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import Huddlz.Test.BrowserHelpers
  import Huddlz.Test.Helpers.RulesCheck
  import PhoenixTest
  import PhoenixTest.Playwright, only: [evaluate: 3]

  alias Huddlz.Communities
  alias Huddlz.Communities.HuddlMessage

  @question "Is there parking?"
  @answer "Yes, behind the hall."

  step "someone wrote in my huddl's chat while I was away", context do
    %{huddl: huddl} = context = my_huddl(context)
    member = agreed(generate(user()))

    # Long enough for the page to scroll all the way to where the chat starts.
    for _ <- 1..20 do
      Ash.Seed.seed!(HuddlMessage, %{huddl_id: huddl.id, author_id: member.id, body: "Hello!"})
    end

    Communities.send_huddl_message!(huddl.id, @question, actor: member)
    context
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

  step "someone reported a message in my huddl's chat", context do
    %{huddl: huddl} = context = my_huddl(context)
    [writer, reader] = [generate(user()), generate(user())]

    # More than the page starts with.
    [message | _] =
      for n <- 60..1//-1 do
        Ash.Seed.seed!(HuddlMessage, %{
          huddl_id: huddl.id,
          author_id: writer.id,
          body: "Hello!",
          sent_at: DateTime.add(DateTime.utc_now(), -n, :minute)
        })
      end

    Communities.report_huddl_message!(message.id, :spam, actor: reader)
    Map.put(context, :message, message)
  end

  step "I open the news of the report in my browser", context do
    conn =
      context.conn
      |> visit("/notifications")
      |> assert_has("body .phx-connected")
      |> click_link("reported")
      |> assert_has("#huddl-chat")
      |> assert_has("body .phx-connected")

    Map.put(context, :conn, conn)
  end

  step "the reported message is in view", context do
    assert_browser(context.conn, """
    (() => {
      const {top, bottom} = document.getElementById("message-#{context.message.id}").getBoundingClientRect()
      return top >= 0 && bottom <= innerHeight
    })()
    """)

    context
  end

  step "someone has removed the message", context do
    Communities.remove_huddl_message!(context.message, authorize?: false)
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

  step "I have my huddl open in a tab I'm not looking at", context do
    %{huddl: huddl} = context = my_huddl(context)

    conn =
      context.conn
      |> visit("/groups/#{huddl.group.slug}/huddlz/#{huddl.id}")
      |> assert_has("body .phx-connected")
      |> focus("blur")

    Map.put(context, :conn, conn)
  end

  step "someone writes in its chat", context do
    Communities.send_huddl_message!(context.huddl.id, @question, actor: agreed(generate(user())))
    assert_has(context.conn, "li", text: @question)
    context
  end

  step "the bell says I have news", context do
    assert_has(context.conn, "a[aria-label='Notifications, 1 unread']")
    context
  end

  step "I look at the tab again", context do
    Map.put(context, :conn, focus(context.conn, "focus"))
  end

  step "the bell has no news", context do
    assert_has(context.conn, "a[aria-label='Notifications']")
    context
  end

  # Playwright's pages always have focus, so say what a real browser would.
  defp focus(conn, event) do
    evaluate(
      conn,
      """
      document.hasFocus = () => #{event == "focus"}
      window.dispatchEvent(new Event("#{event}"))
      """,
      fn _ -> :ok end
    )
  end

  defp my_huddl(context) do
    # The page's words are read in a process of the server's, not of the test's.
    Req.Test.set_req_test_to_shared()
    ExUnit.Callbacks.on_exit(&Req.Test.set_req_test_to_private/0)
    check_says("fine")

    me = agreed(generate(user()))
    group = generate(group(owner_id: me.id, is_public: true, actor: me))
    huddl = generate(huddl(group_id: group.id, creator_id: me.id, actor: me))

    Map.merge(context, %{conn: sign_in(context.conn, me), huddl: %{huddl | group: group}})
  end
end
