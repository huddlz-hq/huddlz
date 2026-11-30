defmodule BrowserCopyHuddlSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Huddlz.Generator
  import Huddlz.Test.BrowserHelpers
  import PhoenixTest
  import PhoenixTest.Playwright, only: [evaluate: 3, press: 3, type: 3]

  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl

  # A copy's fields are found by name: their ids name the huddl copied.
  @title "input[name='form[title]']"

  step "I opened a copied huddl on my phone", context do
    owner = generate(user(role: :user))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    huddl = generate(huddl(group_id: group.id, actor: owner))

    conn =
      context.conn
      |> sign_in(owner)
      |> visit("/groups/#{group.slug}/huddlz/new?copy=#{huddl.id}")
      |> assert_has(".phx-connected")
      |> assert_has("h2", text: "Copied from")

    Map.put(context, :conn, conn)
  end

  step "I opened a copy of an online huddl as one of its group's organizers", context do
    owner = generate(user(role: :user))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    organizer = generate(user(role: :user))

    membership =
      generate(
        group_member(group_id: group.id, user_id: organizer.id, role: "organizer", actor: owner)
      )

    huddl =
      generate(
        huddl(
          title: "Remote pairing hour",
          description: "Bring whatever you are stuck on and pair with someone on it.",
          group_id: group.id,
          actor: owner,
          event_type: :virtual,
          virtual_link: "https://meet.example.com/remote-pairing"
        )
      )

    conn =
      context.conn
      |> sign_in(organizer)
      |> visit("/groups/#{group.slug}/huddlz/new?copy=#{huddl.id}")
      |> assert_has(".phx-connected")
      |> assert_has("h2", text: "Copied from")
      |> assert_has("input", label: "Title", value: huddl.title)

    Map.merge(context, %{conn: conn, owner: owner, membership: membership, source: huddl})
  end

  step "I lose my organizer role", context do
    Communities.change_member_role!(context.membership, :member, actor: context.owner)
    context
  end

  step "that huddl is deleted", context do
    Ash.destroy!(context.source, authorize?: false)
    context
  end

  # Typing leaves keyboard focus in the title while the form is validated.
  step "I type one more character into the title", context do
    conn = type(context.conn, @title, "!")
    Map.put(context, :conn, conn)
  end

  # Each character is its own change; the later ones are on their way before
  # the page has answered the first.
  step "I type several characters into the title in quick succession", context do
    Map.put(context, :conn, type(context.conn, @title, "!!!"))
  end

  # One browser task makes the change and clicks the button, so the save is
  # on its way before the page has answered the change.
  step "I change the title and save a draft before the page answers", context do
    evaluate(
      context.conn,
      """
      (() => {
        const title = document.querySelector("input[name='form[title]']");
        title.focus();
        title.value += '!';
        title.dispatchEvent(new Event('input', {bubbles: true}));
        document.getElementById('save-huddl-draft').click();
      })()
      """,
      fn _ -> :ok end
    )

    context
  end

  step "I type into the title and press Tab", context do
    conn =
      context.conn
      |> type(@title, "!")
      |> press(@title, "Tab")

    Map.put(context, :conn, conn)
  end

  step "my browser loses its connection", context do
    evaluate(context.conn, "window.liveSocket.disconnect()", fn _ -> :ok end)
    assert_browser(context.conn, "!window.liveSocket.isConnected()")
    context
  end

  step "my browser reconnects", context do
    evaluate(context.conn, "window.liveSocket.connect()", fn _ -> :ok end)
    assert_browser(context.conn, "window.liveSocket.isConnected()")
    context
  end

  step "I am told that huddl can no longer be copied", context do
    Map.update!(context, :conn, &assert_has(&1, "*", text: "That huddl can no longer be copied"))
  end

  step "I am told I cannot create huddlz for the group", context do
    Map.update!(
      context,
      :conn,
      &assert_has(&1, "*", text: "You don't have permission to create huddlz for this group")
    )
  end

  step "I am on the group's new huddl page without a copy", context do
    assert_browser(
      context.conn,
      "location.pathname.endsWith('/huddlz/new') && location.search === ''"
    )

    context
  end

  step "the form is still a copy holding what I typed", context do
    conn = assert_has(context.conn, "h2", text: "Copied from")

    assert_browser(conn, """
    document.querySelector('form[phx-submit="save"]').elements['form[title]'].value ===
      #{Jason.encode!("!" <> context.source.title)}
    """)

    context
  end

  step "the form is no longer a copy", context do
    Map.update!(context, :conn, &refute_has(&1, "h2", text: "Copied from"))
  end

  step "no field of the form holds anything from that huddl", context do
    %{title: title, description: description, virtual_link: link} = context.source

    assert_browser(context.conn, """
    (() => {
      const form = document.querySelector('form[phx-submit="save"]');
      const copied = #{Jason.encode!([title, description, link])};
      return !document.getElementById('copy-notice') &&
        form.elements['form[title]'].value === '' &&
        [...form.elements].every(field =>
          copied.every(text => !String(field.value || '').includes(text)));
    })()
    """)

    context
  end

  step "the group has no draft", context do
    # The save was sent before the page left; give it time to have been handled.
    # The copied huddl is gone, so any huddl at all would be that draft.
    for _attempt <- 1..5 do
      assert Huddlz.Repo.aggregate(Huddl, :count) == 0
      Process.sleep(100)
    end

    context
  end

  step "keyboard focus is not put in the title", context do
    assert_browser(context.conn, "document.activeElement.name !== 'form[title]'")
    context
  end

  step "I review the copied description", context do
    PhoenixTest.Playwright.evaluate(
      context.conn,
      "document.getElementsByName('form[description]')[0].scrollIntoView({block: 'center'})",
      fn _ -> :ok end
    )

    context
  end

  step "I can reach Schedule huddl and Save as draft without scrolling", context do
    assert_browser(context.conn, """
    (() => ['publish-huddl', 'save-huddl-draft'].every(id => {
      const button = document.getElementById(id);
      const rect = button.getBoundingClientRect();
      return rect.top >= 0 && rect.bottom <= innerHeight && rect.left >= 0 &&
        rect.right <= innerWidth && rect.height >= 44 &&
        button.contains(document.elementFromPoint(rect.x + rect.width / 2, rect.y + rect.height / 2));
    }))()
    """)

    context
  end
end
