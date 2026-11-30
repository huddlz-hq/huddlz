defmodule BrowserCopyHuddlSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import Huddlz.Test.BrowserHelpers
  import PhoenixTest
  import PhoenixTest.Playwright, only: [press: 3, type: 3]

  alias Huddlz.Communities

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

  # Typing leaves keyboard focus in the title while the form is validated.
  step "I type one more character into the title", context do
    conn = type(context.conn, "#form_title", "!")
    assert_browser(conn, "document.activeElement.name === 'form[title]'")
    Map.put(context, :conn, conn)
  end

  step "I am told that huddl can no longer be copied", context do
    Map.update!(context, :conn, &assert_has(&1, "*", text: "That huddl can no longer be copied"))
  end

  step "every field of the form is empty of that huddl, the title included", context do
    %{title: title, description: description, virtual_link: link} = context.source

    assert_browser(context.conn, """
    (() => {
      const form = document.getElementById('huddl-form');
      const copied = #{Jason.encode!([title, description, link])};
      return form.elements['form[title]'].value === '' &&
        [...form.elements].every(field =>
          copied.every(text => !String(field.value || '').includes(text)));
    })()
    """)

    context
  end

  step "the title still has keyboard focus", context do
    assert_browser(
      context.conn,
      "document.activeElement.name === 'form[title]' && document.activeElement.isConnected"
    )

    context
  end

  # The copy is online; the arrow key moves the choice on to hybrid.
  step "I choose the hybrid format from the keyboard", context do
    conn =
      press(context.conn, "#huddl-form input[name='form[event_type]']:checked", "ArrowDown")

    Map.put(context, :conn, conn)
  end

  step "the format choice still has keyboard focus", context do
    assert_browser(
      context.conn,
      "document.activeElement.name === 'form[event_type]' && document.activeElement.checked"
    )

    context
  end

  step "I review the copied description", context do
    PhoenixTest.Playwright.evaluate(
      context.conn,
      "document.querySelector('#form_description').scrollIntoView({block: 'center'})",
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
