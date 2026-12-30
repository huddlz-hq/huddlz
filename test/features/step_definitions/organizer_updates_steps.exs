defmodule OrganizerUpdatesSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Huddlz.Generator, only: [generate: 1, user: 1]
  import Huddlz.Test.Helpers.Authentication, only: [with_session: 1]
  import Huddlz.Test.Helpers.RulesCheck
  import HuddlzWeb.ApiCase, only: [authenticated_conn: 2, gql_post: 3]
  import Phoenix.ConnTest, only: [build_conn: 0, json_response: 2]
  import PhoenixTest

  require Ash.Query

  alias Huddlz.Accounts
  alias Huddlz.Communities
  alias Huddlz.Communities.{Group, Huddl, HuddlUpdate}
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Apns

  # ── what the check makes of the words ───────────────────────────────

  step "the check finds nothing wrong", context do
    check_says("fine")
    Map.put(context, :check, ["fine", nil, nil])
  end

  step "the check says {string} could read as {string}", %{args: [quote, rule]} = context do
    check_says("unsure", rule, quote)
    context
  end

  step "the check says {string} breaks the rules as {string}",
       %{args: [quote, rule]} = context do
    check_says("breaks", rule, quote)
    context
  end

  step "the check says {string} is {string}", %{args: [quote, rule]} = context do
    check_says("danger", rule, quote)
    Map.put(context, :check, ["danger", rule, quote])
  end

  step "the check can't be reached", context do
    check_unreachable()

    context
  end

  step "nobody has been asked to check anything", context do
    refute_received :words_read
    context
  end

  # ── who's going ─────────────────────────────────────────────────────

  step "{string} has been cancelled", %{args: [title]} = context do
    huddl = find_huddl(title)
    owner = Accounts.get_user!(huddl.group.owner_id, authorize?: false)
    Communities.cancel_huddl!(huddl, nil, actor: owner)
    context
  end

  step "{string} ended more than a week ago", %{args: [title]} = context do
    ended(title, 8)
    context
  end

  step "{string} ended yesterday", %{args: [title]} = context do
    ended(title, 1)
    context
  end

  step "{string} has been archived", %{args: [name]} = context do
    group = Group |> Ash.Query.filter(name == ^name) |> Ash.read_one!(authorize?: false)

    Communities.archive_group!(group,
      actor: Accounts.get_user!(group.owner_id, authorize?: false)
    )

    context
  end

  step "{string} has moved to {string}", %{args: [name, slug]} = context do
    group = Group |> Ash.Query.filter(name == ^name) |> Ash.read_one!(authorize?: false)
    owner = Accounts.get_user!(group.owner_id, authorize?: false)
    Ash.update!(group, %{slug: slug}, action: :update_details, actor: owner)
    context
  end

  step "{string} has been suspended", %{args: [email]} = context do
    Accounts.suspend_user!(find_user(email), "Spam", actor: find_user("staff@example.com"))
    context
  end

  step "{string} doesn't want emails about updates", %{args: [email]} = context do
    user = find_user(email)

    Accounts.update_notification_preferences!(
      user,
      %{preferences: %{"organizer_update" => false}},
      actor: user
    )

    context
  end

  # ── writing on the page ─────────────────────────────────────────────

  step "I send the update {string}", %{args: [words]} = context do
    session = context.session |> fill_in("Your update", with: words) |> click_send("#send-update")
    Map.merge(context, %{session: session, conn: session})
  end

  step "I send the update {string} and close the page while it's being read",
       %{args: [words]} = context do
    scenario = self()
    [says, rule, quote] = context.check

    check_says(says, rule, quote, fn ->
      unless Process.put(:page_closed, true) do
        [sending | _page] = Process.get(:"$callers")
        send(scenario, {:reading, self(), sending})
        receive do: (:page_closed -> :ok)
      end
    end)

    context.session
    |> fill_in("Your update", with: words)
    |> click_button("#send-update", "")
    |> close_while_reading()

    context
  end

  step "I send it again", context do
    session = click_send(context.session, "#send-update")
    Map.merge(context, %{session: session, conn: session})
  end

  step "I send it as it is", context do
    session = click_send(context.session, "#send-update-as-is")
    Map.merge(context, %{session: session, conn: session})
  end

  step "I change the update to {string}", %{args: [words]} = context do
    session = fill_in(context.session, "Your update", with: words)
    Map.merge(context, %{session: session, conn: session})
  end

  step "I remove the update {string}", %{args: [words]} = context do
    session =
      context.session
      |> assert_has("li", text: words)
      |> click_button("Remove Olive Owner's update from")
      |> assert_has("[role=dialog]", text: words)
      |> click_button("Remove update")

    Map.merge(context, %{session: session, conn: session})
  end

  step "I can't write an update", context do
    context.session |> refute_has("button", text: "Send") |> refute_has("textarea")
    context
  end

  step "I can't remove an update", context do
    refute_has(context.session, "button", text: "Remove")
    context
  end

  step "the update is sent to {int} people", %{args: [count]} = context do
    assert_has(context.session, "[role=status]", text: "Sent to #{count} people.")
    context
  end

  step "the update {string} is on the page", %{args: [words]} = context do
    assert_has(context.session, "li", text: words)
    context
  end

  step "the update {string} is not on the page", %{args: [words]} = context do
    refute_has(context.session, "li", text: words)
    context
  end

  step "I'm asked whether to send it as it is, because {string} could read as {string}",
       %{args: [quote, rule]} = context do
    context.session
    |> assert_has("[role=alert]", text: "“#{quote}” could read as #{rule}")
    |> assert_has("button", text: "Send it as it is")

    context
  end

  step "I'm told {string} looks like {string}, and to change the words",
       %{args: [quote, rule]} = context do
    context.session
    |> assert_has("[role=alert]", text: "“#{quote}” looks like #{rule}")
    |> assert_has("[role=alert]", text: "Change the words and send it again.")
    |> refute_has("button", text: "Send it as it is")

    context
  end

  step "I'm no longer asked whether to send it as it is", context do
    refute_has(context.session, "button", text: "Send it as it is")
    context
  end

  step "I'm told {string} reads as {string}, and that huddlz staff will look at it",
       %{args: [quote, rule]} = context do
    context.session
    |> assert_has("[role=alert]", text: "Not sent.")
    |> assert_has("[role=alert]",
      text: "“#{quote}” reads as #{rule}. huddlz staff will look at it."
    )

    context
  end

  step "I'm told it couldn't be checked and to try again", context do
    context.session
    |> assert_has("[role=alert]",
      text: "Not sent yet. We can't check messages right now. Try again in a few minutes.",
      exact: true
    )

    context
  end

  # ── sent some other way ─────────────────────────────────────────────

  step "{string} has sent the update {string} about {string}",
       %{args: [email, words, title]} = context do
    user = find_user(email)
    check_says("fine")

    unless Accounts.User.agreed_to_rules_check?(user),
      do: Accounts.agree_to_rules_check!(user, actor: user)

    Communities.send_huddl_update!(find_huddl(title).id, words, actor: user)
    context
  end

  step "{string} removes the update {string}", %{args: [email, words]} = context do
    Communities.remove_huddl_update!(find_update(words), actor: find_user(email))
    context
  end

  step "{string} can't send an update about {string}", %{args: [email, title]} = context do
    assert {:error, _refused} =
             Communities.send_huddl_update(find_huddl(title).id, "Hello all",
               actor: find_user(email)
             )

    assert updates() == []
    context
  end

  step "no update has been sent", context do
    context = deliver_queued(context)
    assert updates() == []
    refute Enum.any?(context.emails, &(&1.subject =~ "update from"))
    context
  end

  # ── what people get ─────────────────────────────────────────────────

  step "{string} gets the update by email, on their phone and in their inbox",
       %{args: [email]} = context do
    [%{body: words}] = updates()
    context = deliver_queued(context)

    assert [mail] = emails_to(context, email)
    assert mail.subject =~ "update from Olive Owner"
    assert mail.text_body =~ words

    assert words in pushes_to(email)
    assert inbox(email) == [words]
    context
  end

  step "{string} doesn't get the update", %{args: [email]} = context do
    context = deliver_queued(context)
    assert emails_to(context, email) == []
    assert pushes_to(email) == []
    assert inbox(email) == []
    context
  end

  step "{string} hears of the cancellation, and nothing about the update",
       %{args: [email]} = context do
    context = deliver_queued(context)

    assert Enum.any?(context.emails, fn mail ->
             mail.subject =~ "Cancelled" and Enum.any?(mail.to, fn {_name, to} -> to == email end)
           end)

    assert emails_to(context, email) == []

    [%{body: words}] = updates()
    refute words in pushes_to(email)
    context
  end

  step "{string} gets no email about it", %{args: [email]} = context do
    context = deliver_queued(context)
    assert emails_to(context, email) == []
    context
  end

  step "{string} gets nothing about it by email or on their phone",
       %{args: [email]} = context do
    context = deliver_queued(context)
    assert emails_to(context, email) == []
    assert pushes_to(email) == []
    context
  end

  step "{string} finds the update in their inbox", %{args: [email]} = context do
    [%{body: words}] = updates()
    assert inbox(email) == [words]
    context
  end

  step "I open the notification in my inbox", context do
    session = context.session |> visit("/notifications") |> click_link("Open")
    Map.merge(context, %{session: session, conn: session})
  end

  step "the email to {string} links to the huddl under {string}",
       %{args: [email, slug]} = context do
    context = deliver_queued(context)
    assert [mail] = emails_to(context, email)
    assert mail.text_body =~ "/groups/#{slug}/huddlz/"
    context
  end

  step "{string} can no longer read it from their inbox", %{args: [email]} = context do
    assert inbox(email) == []
    context
  end

  # ── huddlz staff ────────────────────────────────────────────────────

  step "{string} is told right away that words were held", %{args: [email]} = context do
    context = deliver_queued(context)
    assert [%{subject: "Held for you to look at" <> _}] = emails_to(context, email)
    context
  end

  step "another administrator has handled it", context do
    admin = generate(user(role: :admin))
    [report] = Accounts.list_account_reports!(false, actor: admin)
    Accounts.mark_report_handled!(report, actor: admin)
    context
  end

  step "staff have {int} thing(s) to look at", %{args: [count]} = context do
    staff = find_user("staff@example.com")
    assert Accounts.count_account_reports!(false, actor: staff) == count
    context
  end

  # ── the app ─────────────────────────────────────────────────────────

  step "{string} agrees to the check from the app", %{args: [email]} = context do
    %{id: id} = user = find_user(email)

    assert %{"agreeToRulesCheck" => %{"errors" => []}} =
             app(
               user,
               "mutation($id: ID!) { agreeToRulesCheck(id: $id) { errors { message } } }",
               %{
                 id: id
               }
             )

    context
  end

  step "{string} sends {string} about {string} from the app",
       %{args: [email, words, title]} = context do
    input = %{huddlId: find_huddl(title).id, body: words}
    Map.merge(context, %{app_input: input, app_errors: send_from_app(email, input)})
  end

  step "{string} sends it as it is from the app", %{args: [email]} = context do
    assert send_from_app(email, Map.put(context.app_input, :sendAsIs, true)) == []
    context
  end

  step "{string} tries to send it as it is from the app", %{args: [email]} = context do
    errors = send_from_app(email, Map.put(context.app_input, :sendAsIs, true))
    Map.put(context, :app_errors, errors)
  end

  step "the app says it breaks the rules as {string}", %{args: [rule]} = context do
    assert [%{"code" => "breaks_rules", "vars" => vars}] = context.app_errors
    vars = if is_binary(vars), do: Jason.decode!(vars), else: vars
    assert vars["rule"] == rule
    context
  end

  step "the app says they need to agree first", context do
    assert [%{"code" => "agreement_required"}] = context.app_errors
    context
  end

  step "the app says {string} could read as {string}", %{args: [quote, rule]} = context do
    assert [%{"code" => "confirmation_required", "vars" => vars}] = context.app_errors
    vars = if is_binary(vars), do: Jason.decode!(vars), else: vars
    assert %{"quote" => ^quote, "rule" => ^rule} = vars
    context
  end

  step "{string} reads {string} from {string} in the app",
       %{args: [email, words, author]} = context do
    assert %{"huddlUpdates" => [%{"body" => ^words, "authorName" => ^author}]} =
             read_in_app(email, context)

    context
  end

  step "{string} reads only that there is {int} update in the app",
       %{args: [email, count]} = context do
    assert %{"huddlUpdates" => [], "getHuddl" => %{"updateCount" => ^count}} =
             read_in_app(email, context)

    context
  end

  # ── helpers ─────────────────────────────────────────────────────────

  # Words are read beside the page, so wait for what comes of it.
  defp click_send(session, button) do
    session |> click_button(button, "") |> unwrap(&Phoenix.LiveViewTest.render_async(&1, 5_000))
  end

  # Waits for the sending to be done, with or without the page.
  defp close_while_reading(session) do
    assert_receive {:reading, reader, sending}, 5_000
    done = Process.monitor(sending)

    {_ref, _topic, browser} = session.view.proxy
    Process.unlink(browser)
    GenServer.stop(session.view.pid, {:shutdown, :closed})

    send(reader, :page_closed)
    assert_receive {:DOWN, ^done, :process, _sending, _reason}, 5_000
  end

  defp ended(title, days_ago) do
    ends_at = DateTime.add(DateTime.utc_now(), -days_ago * 24, :hour)

    title
    |> find_huddl()
    |> Ash.Seed.update!(%{starts_at: DateTime.add(ends_at, -2, :hour), ends_at: ends_at})
  end

  # Sends every email and push that's waiting. Each person has a phone named after them.
  defp deliver_queued(context) do
    scenario = self()

    Req.Test.stub(Apns, fn conn ->
      %{"aps" => %{"alert" => alert}} = conn |> Req.Test.raw_body() |> Jason.decode!()
      send(scenario, {:pushed, List.last(conn.path_info), alert["body"]})
      Plug.Conn.send_resp(conn, 200, "{}")
    end)

    for email <- ["maya@example.com", "sam@example.com", "quinn@example.com"], do: phone(email)
    Oban.drain_queue(queue: :notifications, with_recursion: true)
    Oban.drain_queue(queue: :push, with_recursion: true)
    Map.put(context, :emails, Map.get(context, :emails, []) ++ mailbox())
  end

  defp phone(email) do
    Notifications.register_push_device!(%{platform: :ios, token: token(email)},
      actor: email |> find_user() |> with_session()
    )
  end

  defp token(email), do: Base.encode16(email, case: :lower)

  defp mailbox do
    receive do
      {:email, mail} -> [mail | mailbox()]
    after
      0 -> []
    end
  end

  defp emails_to(context, email) do
    Enum.filter(context.emails, fn mail ->
      Enum.any?(mail.to, fn {_name, to} -> to == email end) and
        mail.subject =~ ~r/update from|Held for you/
    end)
  end

  defp pushes_to(email) do
    phone = token(email)
    {:messages, messages} = Process.info(self(), :messages)
    for {:pushed, ^phone, body} <- messages, do: body
  end

  # What the updates in someone's inbox say, leaving out those they can't read.
  defp inbox(email) do
    %{results: notifications} =
      Notifications.list_for_user!(actor: find_user(email), page: [limit: 100])

    for %{trigger: "organizer_update", description: words} <- notifications, words, do: words
  end

  defp send_from_app(email, input) do
    query = """
    mutation($input: SendHuddlUpdateInput!) {
      sendHuddlUpdate(input: $input) { result { id } errors { code message vars } }
    }
    """

    email |> find_user() |> app(query, %{input: input}) |> get_in(["sendHuddlUpdate", "errors"])
  end

  defp read_in_app(email, %{app_input: %{huddlId: id}}) do
    query = """
    query($id: ID!) {
      huddlUpdates(huddlId: $id) { body authorName }
      getHuddl(id: $id) { updateCount }
    }
    """

    email |> find_user() |> app(query, %{id: id})
  end

  defp app(user, query, variables) do
    body =
      build_conn() |> authenticated_conn(user) |> gql_post(query, variables) |> json_response(200)

    refute Map.has_key?(body, "errors"), inspect(body)
    body["data"]
  end

  defp updates, do: Ash.read!(HuddlUpdate, authorize?: false)

  defp find_update(words),
    do: HuddlUpdate |> Ash.Query.filter(body == ^words) |> Ash.read_one!(authorize?: false)

  defp find_user(email), do: Accounts.get_by_email!(email, authorize?: false)

  defp find_huddl(title) do
    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(title == ^title)
    |> Ash.Query.load(:group)
    |> Ash.read_one!(authorize?: false)
  end
end
