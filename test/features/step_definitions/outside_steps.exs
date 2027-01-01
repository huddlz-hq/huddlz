defmodule OutsideSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import Huddlz.Test.Helpers.Authentication, only: [login: 2]

  import PhoenixTest,
    only: [assert_has: 3, click_button: 2, fill_in: 3, refute_has: 3, submit: 1, visit: 2]

  alias Huddlz.Accounts

  @places %{
    "Pour Mike's, County Road 210" => {30.07008, -81.49119},
    "DOS Coffee & Wine, San Marco Avenue" => {29.91994, -81.32391},
    "Boat Drinks over two lines" => {29.89506, -81.31454},
    "Marfa" => {30.3095, -104.0206}
  }

  step "a public group {string} meets around St. Augustine", %{args: [name]} = context do
    owner = generate(user())
    group = generate(group(name: name, is_public: true, actor: owner))
    Map.merge(context, %{outside_owner: owner, outside_group: group})
  end

  step "these huddlz of {string}:", context do
    for row <- context.datatable.maps, do: add_huddl(context, row)
    context
  end

  # It carries the group's own coordinates, as online huddlz do.
  step "{string} has an online huddl titled {string}", %{args: [_group, title]} = context do
    generate(
      huddl_at_location(
        group_id: context.outside_group.id,
        creator_id: context.outside_owner.id,
        title: title,
        event_type: :virtual,
        physical_location: nil,
        virtual_link: "https://example.com/call",
        latitude: 29.9075,
        longitude: -81.314
      )
    )

    context
  end

  step "I am signed in as the owner of {string}", context do
    Map.put(context, :session, login(context.conn, context.outside_owner))
  end

  step "I open Outside", context do
    Map.put(context, :session, visit(context[:session] || context.conn, "/outside"))
  end

  step "{string} is listed as coming up at {string}", %{args: [title, where]} = context do
    assert_listed(context, "Coming up", title, where)
  end

  step "{string} is listed as over at {string}", %{args: [title, where]} = context do
    assert_listed(context, "Already happened", title, where)
  end

  step "I say I like Outside", context do
    Map.update!(context, :session, &click_button(&1, "Yes"))
  end

  step "I change my mind about liking Outside", context do
    Map.update!(context, :session, &click_button(&1, "Not really"))
  end

  step "I say I would change {string}", %{args: [words]} = context do
    Map.update!(context, :session, fn session ->
      session |> fill_in("What would you change?", with: words) |> submit()
    end)
  end

  step "I can email support about Outside", context do
    context.session
    |> assert_has("a[href^='mailto:support@huddlz.com']", text: "Tell us")
    |> refute_has("button", text: "Not really")

    context
  end

  step "an administrator sees that Outside has {int} people who like it and {int} who does not",
       %{args: [likes, dislikes]} = context do
    admin = Accounts.get_by_email!("admin@example.com", authorize?: false)

    session =
      Phoenix.ConnTest.build_conn()
      |> login(admin)
      |> visit("/admin/outside")
      |> assert_has("p", text: "#{likes} like it, #{dislikes} don’t")

    Map.put(context, :admin_session, session)
  end

  step "the administrator reads {string} from {string}", %{args: [words, name]} = context do
    assert_has(context.admin_session, "li", text: words)
    assert_has(context.admin_session, "li", text: name)
    context
  end

  step "{string} would change {string} about Outside", %{args: [email, words]} = context do
    person = Accounts.get_by_email!(email, authorize?: false)
    Accounts.give_outside_feedback!(true, words, actor: person)
    context
  end

  step "I cannot open what people said about Outside", context do
    session = visit(context.session, "/admin/outside")
    refute_has(session, "h1", text: "What people say about Outside")
    refute_has(session, "p", text: "More benches")
    context
  end

  defp assert_listed(context, heading, title, where) do
    section = "section[aria-label='#{heading}'] li"
    assert_has(context.session, section, text: title)
    assert_has(context.session, section, text: where)
    context
  end

  defp add_huddl(%{outside_group: group, outside_owner: owner}, row) do
    {latitude, longitude} = @places[row["where"]]
    starts_at = DateTime.add(DateTime.utc_now(), String.to_integer(row["starts in days"]), :day)

    generate(
      past_huddl(
        group_id: group.id,
        creator_id: owner.id,
        title: row["title"],
        physical_location: String.replace(row["where"], " over two lines", "\n123 San Marco Ave"),
        latitude: latitude,
        longitude: longitude,
        starts_at: starts_at,
        ends_at: DateTime.add(starts_at, 2, :hour),
        is_private: row["kept to"] == "members",
        cancelled_at: if(row["kept to"] == "nobody", do: DateTime.utc_now()),
        draft: row["kept to"] == "drafts"
      )
    )
  end
end
