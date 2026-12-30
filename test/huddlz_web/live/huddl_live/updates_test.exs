defmodule HuddlzWeb.HuddlLive.UpdatesTest do
  use HuddlzWeb.ConnCase, async: true

  import Huddlz.Test.Helpers.RulesCheck
  import Phoenix.LiveViewTest, except: [assert_has: 3]

  alias Huddlz.Communities.HuddlUpdate

  setup %{conn: conn} do
    owner = agreed(generate(user()))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    huddl = generate(huddl(group_id: group.id, creator_id: owner.id, actor: owner))

    {:ok, view, _html} =
      conn |> login(owner) |> live("/groups/#{group.slug}/huddlz/#{huddl.id}")

    %{view: view}
  end

  test "words stopped without a rule to point to aren't said to break one", %{view: view} do
    check_says("breaks")
    view |> form("#update-form", update: %{words: "See you there"}) |> render_submit()
    answer = view |> render_async(5_000) |> LazyHTML.from_fragment() |> LazyHTML.text()

    assert answer |> String.split() |> Enum.join(" ") =~
             "This may go against the Code of Conduct. Change the words and send it again."
  end

  # Both can already be on their way when the warning goes from the page.
  test "a warning lets through the words it was about, and no others", %{view: view} do
    check_says("unsure", "a threat", "destroy you all")

    view
    |> form("#update-form", update: %{words: "I will destroy you all at Catan"})
    |> render_submit()

    assert render_async(view, 5_000) =~ "Send this as it is?"

    view
    |> form("#update-form", update: %{words: "I will destroy you all on Sunday"})
    |> render_change()

    render_click(view, "send_update_as_is")

    assert render_async(view, 5_000) =~ "Send this as it is?"
    assert Ash.read!(HuddlUpdate, authorize?: false) == []

    view |> form("#update-form", update: %{words: ""}) |> render_change()
    assert render_click(view, "send_update_as_is") =~ "Write something first."
  end
end
