defmodule OutsideSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import Huddlz.Test.Helpers.Authentication, only: [login: 2]

  import PhoenixTest,
    only: [
      assert_has: 3,
      choose: 3,
      click_button: 2,
      click_button: 3,
      click_link: 2,
      fill_in: 3,
      refute_has: 2,
      refute_has: 3,
      submit: 1,
      visit: 2,
      within: 3
    ]

  alias Huddlz.Accounts
  alias Huddlz.Outside
  alias Huddlz.Outside.FindNeighborhoods
  alias Huddlz.Outside.Visit
  alias Huddlz.Test.PaperTown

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
    Map.put(context, :outside_huddlz, Enum.map(context.datatable.maps, &add_huddl(context, &1)))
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

  step "I look at the past huddlz", context do
    Map.update!(context, :session, &click_button(&1, "Past"))
  end

  step "I look at the huddlz coming up", context do
    Map.update!(context, :session, &click_button(&1, "Coming up"))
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
    session =
      context
      |> open_admin()
      |> assert_has("section", text: "#{likes} like it, #{dislikes} don’t")

    Map.put(context, :admin_session, session)
  end

  step "the administrator reads {string} from {string}", %{args: [words, name]} = context do
    assert_has(context.admin_session, "li", text: words)
    assert_has(context.admin_session, "li", text: name)
    context
  end

  step "{string} would change {string} about Outside", %{args: [email, words]} = context do
    person = Accounts.get_by_email!(email, authorize?: false)
    Outside.give_feedback!(true, words, actor: person)
    context
  end

  step "I cannot open what people said about Outside", context do
    session = visit(context.session, "/admin/outside")
    refute_has(session, "h2", text: "What people say")
    refute_has(session, "p", text: "More benches")
    context
  end

  # ---------- waves ----------

  step "a visitor has Outside open", context do
    Map.put(context, :visitor_session, visit(Phoenix.ConnTest.build_conn(), "/outside"))
  end

  step "I wave at {string}", %{args: [title]} = context do
    Map.update!(context, :session, &click_button(&1, wave_button(title), "Wave"))
  end

  step "I take back my wave at {string}", %{args: [title]} = context do
    Map.update!(context, :session, &click_button(&1, wave_button(title), "You waved"))
  end

  step "{string} has waved at {string}", %{args: [email, title]} = context do
    person = Accounts.get_by_email!(email, authorize?: false)
    huddl = Enum.find(context.outside_huddlz, &(&1.title == title))
    Outside.leave_wave!(huddl.id, :hi, actor: person)
    Map.put(context, :current_user, person)
  end

  step "an administrator viewing as {string} tries to take back the wave at {string}",
       %{args: [email, title]} = context do
    session =
      context
      |> open_admin()
      |> visit("/admin/users")
      |> click_link("View as #{email}")
      |> visit("/outside")
      |> click_button(wave_button(title), "You waved")

    Map.put(context, :session, session)
  end

  step "I cannot wave at {string}", %{args: [title]} = context do
    refute_has(context.session, wave_button(title))
    context
  end

  step "the visitor sees {string} at {string}, and not whose it is",
       %{args: [waves, title]} = context do
    context.visitor_session
    |> assert_has("li", text: title)
    |> assert_has("li", text: waves)
    |> refute_has("body", text: context.current_user.display_name)

    context
  end

  step "the visitor sees no wave at {string}", %{args: [title]} = context do
    context.visitor_session |> assert_has("li", text: title) |> refute_has("li", text: "wave")
    context
  end

  # ---------- a character ----------

  step "I put on a {string} top and wear my hair in a {string}", %{args: [top, hair]} = context do
    Map.update!(context, :session, fn session ->
      session
      |> choose("[data-part='coat'] input", top)
      |> choose("[data-part='style'] input", hair)
    end)
  end

  step "I still wear a {string} top and my hair in a {string}", %{args: [top, hair]} = context do
    for {part, name} <- [{"coat", top}, {"style", hair}] do
      assert_has(context.session, "[data-part='#{part}'] label:has(input[checked])", text: name)
    end

    context
  end

  # ---------- neighborhoods ----------

  step "huddlz makes the neighborhoods that are missing", context do
    PaperTown.stub("Marfa")
    :ok = FindNeighborhoods.perform(%Oban.Job{})
    %{success: 1, failure: 0} = Oban.drain_queue(queue: :neighborhoods)
    context
  end

  step "an administrator renames the neighborhood {string} to {string}",
       %{args: [name, better]} = context do
    context
    |> open_admin()
    |> within("##{row(name)}", fn row ->
      row |> fill_in("Name of #{name}", with: better) |> click_button("Rename")
    end)
    |> assert_has("[role='alert']", text: "Renamed.")

    context
  end

  step "an administrator hides the neighborhood {string}", %{args: [name]} = context do
    context
    |> open_admin()
    |> within("##{row(name)}", &click_button(&1, "Hide"))
    |> assert_has("##{row(name)} button", text: "Show")

    context
  end

  step "I go to {string} from there", %{args: [area]} = context do
    Map.update!(
      context,
      :session,
      &within(&1, "#outside-list", fn list -> click_link(list, area) end)
    )
  end

  step "I open the area around {string}", %{args: [name]} = context do
    Map.update!(context, :session, &visit(&1, "/outside?area=#{neighborhood(name).area_id}"))
  end

  defp row(name), do: "neighborhood-#{neighborhood(name).id}"

  defp neighborhood(name),
    do: Enum.find(Outside.list_neighborhoods!(authorize?: false), &(&1.name == name))

  # ---------- usage ----------

  step "people came by on these days:", context do
    for row <- context.datatable.maps, page <- [:outside, :discover] do
      user_id = user_id(row["who"])
      days = String.to_integer(row[if(page == :outside, do: "Outside", else: "Discover")])

      for ago <- Enum.take(0..30, days) do
        Ash.Seed.seed!(Visit, %{
          page: page,
          day: Date.add(Date.utc_today(), -ago),
          visitor: user_id || row["who"],
          user_id: user_id
        })
      end
    end

    context
  end

  step "{string} opened a huddl from Outside and RSVPd to it", %{args: [email]} = context do
    person = Accounts.get_by_email!(email, authorize?: false)
    Outside.mark_rsvped!(:outside, person.id, actor: person)
    context
  end

  step "an administrator reads {string}", %{args: [words]} = context do
    Map.put(context, :admin_session, context |> open_admin() |> assert_has("h2", text: words))
  end

  step "the administrator sees these figures:", context do
    for {row, n} <- Enum.with_index(context.datatable.maps, 1) do
      line = "#outside-usage tbody tr:nth-child(#{n})"
      assert_has(context.admin_session, "#{line} th", text: row["what"])
      assert_has(context.admin_session, "#{line} td:nth-child(2)", text: row["Outside"])
      assert_has(context.admin_session, "#{line} td:nth-child(3)", text: row["Discover"])
    end

    context
  end

  defp user_id(who) do
    if who =~ "@", do: Accounts.get_by_email!(who, authorize?: false).id
  end

  defp open_admin(_context) do
    admin = Accounts.get_by_email!("admin@example.com", authorize?: false)
    Phoenix.ConnTest.build_conn() |> login(admin) |> visit("/admin/outside")
  end

  defp wave_button(title), do: "button[aria-label='Wave at #{title}']"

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
