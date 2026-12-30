defmodule BrowserOrganizerUpdatesSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Huddlz.Generator
  import Huddlz.Test.BrowserHelpers
  import Huddlz.Test.Helpers.RulesCheck
  import PhoenixTest

  alias Huddlz.Communities
  alias Huddlz.Communities.HuddlUpdate

  @words "The side door is open."

  step "I'm writing an update on a huddl's page in my browser", context do
    writing(context)
  end

  step "I sent an update from a huddl's page in my browser, and it's being read", context do
    %{conn: conn} = context = writing(context)
    scenario = self()

    check_says("fine", nil, nil, fn ->
      [sending | _page] = Process.get(:"$callers")
      send(scenario, {:reading, self(), sending})
      receive do: (:done -> :ok)
    end)

    conn = conn |> click_button("Send to 1 person") |> assert_has("button", text: "Checking…")
    assert_receive {:reading, reader, sending}, 5_000
    Map.merge(context, %{conn: conn, reader: reader, sending: sending})
  end

  step "the update goes out", context do
    done = Process.monitor(context.sending)
    send(context.reader, :done)
    assert_receive {:DOWN, ^done, :process, _sending, _reason}, 5_000
    assert [%{body: @words}] = Ash.read!(HuddlUpdate, authorize?: false)
    context
  end

  step "I send another one from my phone", context do
    check_says("fine")
    Communities.send_huddl_update!(context.huddl.id, "Bring a coat.", actor: context.owner)
    context
  end

  step "another organizer removes it", context do
    organizer = generate(user())

    generate(
      group_member(
        group_id: context.group.id,
        user_id: organizer.id,
        role: :organizer,
        actor: context.owner
      )
    )

    [update] = Ash.read!(HuddlUpdate, authorize?: false)
    Communities.remove_huddl_update!(update, actor: organizer)
    context
  end

  step "I send it a second time", context do
    Map.put(context, :conn, click_button(context.conn, "Send to 1 person"))
  end

  step "I'm told it's already being checked", context do
    assert_has(context.conn, "[role=alert]", text: "These words are already being checked.")
    context
  end

  step "I'm told the update was sent", context do
    assert_has(context.conn, "[role=status]", text: "Sent.")
    context
  end

  step "there's nothing left to send", context do
    assert_has(context.conn, "textarea", label: "Your update", value: "")
    context
  end

  step "what I was writing is still there", context do
    assert_has(context.conn, "textarea", label: "Your update", value: @words)
    context
  end

  defp writing(context) do
    # The page's words are read in a process of the server's, not of the test's.
    Req.Test.set_req_test_to_shared()
    ExUnit.Callbacks.on_exit(&Req.Test.set_req_test_to_private/0)

    owner = agreed(generate(user()))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    huddl = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))
    Communities.rsvp_huddl!(huddl, actor: generate(user()))

    conn =
      context.conn
      |> sign_in(owner)
      |> visit("/groups/#{group.slug}/huddlz/#{huddl.id}")
      |> assert_has("body .phx-connected")
      |> fill_in("Your update", with: @words)

    Map.merge(context, %{conn: conn, group: group, huddl: huddl, owner: owner})
  end
end
