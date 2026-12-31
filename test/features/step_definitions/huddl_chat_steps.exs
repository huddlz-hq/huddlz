defmodule HuddlChatSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Huddlz.Test.Helpers.RulesCheck
  import PhoenixTest

  require Ash.Query

  alias Huddlz.Accounts
  alias Huddlz.Communities
  alias Huddlz.Communities.{Huddl, HuddlMessage}
  alias Huddlz.Notifications

  # ── written by someone else ─────────────────────────────────────────

  step "{string} has written {string} in the chat of {string}",
       %{args: [email, words, title]} = context do
    user = email |> find_user() |> agreed()
    check_says("fine")
    Communities.send_huddl_message!(find_huddl(title).id, words, actor: user)
    context
  end

  step "{int} messages have been written in the chat of {string}",
       %{args: [count, title]} = context do
    huddl = find_huddl(title)
    author = find_user("sam@example.com")

    for n <- 1..count do
      Ash.Seed.seed!(HuddlMessage, %{
        huddl_id: huddl.id,
        author_id: author.id,
        body: "Message #{n}",
        sent_at: DateTime.add(DateTime.utc_now(), n - count, :minute)
      })
    end

    context
  end

  step "{string} hasn't confirmed their address", %{args: [email]} = context do
    email |> find_user() |> Ash.Seed.update!(%{confirmed_at: nil})
    context
  end

  # ── on the page ─────────────────────────────────────────────────────

  step "I send the message {string}", %{args: [words]} = context do
    context.session |> fill_in("Your message", with: words) |> click_send("Send") |> on(context)
  end

  step "I delete my message {string}", %{args: [words]} = context do
    context.session
    |> click_button("Delete your message: #{words}")
    |> click_button("Delete message")
    |> on(context)
  end

  step "I report {string} as {string}", %{args: [whose, reason]} = context do
    context.session
    |> click_button("Report #{whose}")
    |> choose(reason)
    |> click_button("Send report")
    |> on(context)
  end

  step "I report {string} without saying what's wrong", %{args: [whose]} = context do
    context.session
    |> click_button("Report #{whose}")
    |> click_button("Send report")
    |> on(context)
  end

  step "I close the dialog", context do
    context.session |> click_button("[role='dialog'] button", "Cancel") |> on(context)
  end

  step "I look away from the page", context do
    context.session |> unwrap(&Phoenix.LiveViewTest.render_hook(&1, "leave_chat")) |> on(context)
  end

  step "I look at the page", context do
    context.session |> unwrap(&Phoenix.LiveViewTest.render_hook(&1, "read_chat")) |> on(context)
  end

  step "I can't write in the chat", context do
    context.session
    |> refute_has("textarea", label: "Your message")
    |> refute_has("button", text: "Write a message")

    context
  end

  step "the message {string} is in the chat", %{args: [words]} = context do
    assert_has(context.session, "li", text: words)
    context
  end

  step "the message {string} is not in the chat", %{args: [words]} = context do
    refute_has(context.session, "li", text: words)
    context
  end

  step "the chat reads, from first to last:", context do
    for {[words], position} <- Enum.with_index(context.datatable.raw, 1) do
      assert_has(context.session, "ol li", text: words, at: position)
    end

    context
  end

  step "the message {string} is marked as an organizer's", %{args: [words]} = context do
    within(context.session, message(words), &assert_has(&1, "*", text: "Organizer", exact: true))
    context
  end

  step "the message {string} is not marked as an organizer's", %{args: [words]} = context do
    within(context.session, message(words), &refute_has(&1, "*", text: "Organizer", exact: true))
    context
  end

  step "the message {string} is marked as reported for {string}",
       %{args: [words, reason]} = context do
    within(context.session, message(words), &assert_has(&1, "*", text: "Reported: #{reason}"))
    context
  end

  step "the message {string} is not marked as reported", %{args: [words]} = context do
    within(context.session, message(words), &refute_has(&1, "*", text: "Reported"))
    context
  end

  step "{string} can't read or write in the chat of {string}",
       %{args: [email, title]} = context do
    user = find_user(email)
    huddl = find_huddl(title)

    assert Communities.list_huddl_messages!(huddl.id, actor: user) == []
    refute Communities.can_send_huddl_message?(user, huddl.id, "Hello")
    context
  end

  step "nothing has been written in the chat", context do
    assert Ash.read!(HuddlMessage, authorize?: false) == []
    context
  end

  # ── what people hear ────────────────────────────────────────────────

  step "{string} has {int} unread notification(s) about the chat",
       %{args: [email, count]} = context do
    assert length(unread(email, "chat_messages")) == count
    context
  end

  step "nobody gets an email about the chat", context do
    Oban.drain_queue(queue: :notifications, with_recursion: true)
    refute Enum.any?(mailbox(), &(&1.subject =~ ~r/chat|message/i))
    context
  end

  step "{string} is told by email and in their inbox that a message was reported as {string}",
       %{args: [email, reason]} = context do
    context = collect_mail(context)
    assert [mail] = mail_to(context, email, "A message was reported")
    assert mail.text_body =~ reason
    refute mail.text_body =~ "Sam Rivera"
    assert [_told] = unread(email, "message_reported")
    context
  end

  step "{string} is told by email and in their inbox that an account was reported",
       %{args: [email]} = context do
    context = collect_mail(context)
    assert [mail] = mail_to(context, email, "An account was reported")
    refute mail.text_body =~ "They wrote in the chat"
    assert [_told] = unread(email, "account_reported")
    context
  end

  step "{string} is told by email and in their inbox that {int} people's reports paused a chat",
       %{args: [email, count]} = context do
    context = collect_mail(context)
    title = "Chat paused after #{count} people reported: Spam or scam"
    assert [_mail] = mail_to(context, email, title)
    assert Enum.any?(unread(email, "account_reported"), &(&1.title == title))
    context
  end

  step "{string} isn't told that a message was reported", %{args: [email]} = context do
    assert unread(email, "message_reported") == []
    context
  end

  # ── helpers ─────────────────────────────────────────────────────────

  # Words are read beside the page, so wait for what comes of it.
  defp click_send(session, button) do
    session
    |> click_button("#send-message", button)
    |> unwrap(&Phoenix.LiveViewTest.render_async(&1, 5_000))
  end

  defp message(words) do
    %{id: id} =
      HuddlMessage |> Ash.Query.filter(body == ^words) |> Ash.read_one!(authorize?: false)

    "#message-#{id}"
  end

  defp on(session, context), do: Map.merge(context, %{session: session, conn: session})

  defp unread(email, trigger) do
    Notifications.list_for_user!(
      actor: find_user(email),
      query: [filter: [trigger: trigger, read_at: [is_nil: true]]]
    )
  end

  # Mail is only here to be read once, and a scenario may ask about it twice.
  defp collect_mail(context) do
    Oban.drain_queue(queue: :notifications, with_recursion: true)
    Map.update(context, :mail, mailbox(), &(&1 ++ mailbox()))
  end

  defp mail_to(context, email, about) do
    Enum.filter(context.mail, fn mail ->
      match?([{_name, ^email}], mail.to) and mail.subject =~ about
    end)
  end

  defp mailbox do
    receive do
      {:email, mail} -> [mail | mailbox()]
    after
      0 -> []
    end
  end

  defp find_user(email), do: Accounts.get_by_email!(email, authorize?: false)

  defp find_huddl(title) do
    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(title == ^title)
    |> Ash.read_one!(authorize?: false)
  end
end
