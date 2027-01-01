defmodule GroupCalendarSteps do
  use Cucumber.StepDefinition

  import Huddlz.Generator
  import Huddlz.Test.Helpers.Authentication, only: [login: 2]
  import Phoenix.LiveViewTest, only: [put_connect_params: 2]
  import PhoenixTest

  alias Huddlz.Communities

  step "{string} is a public group run by {string}", %{args: [name, email]} = context do
    owner = Enum.find(context.users, &(to_string(&1.email) == email))
    group = generate(group(name: name, owner_id: owner.id, is_public: true, actor: owner))
    Map.merge(context, %{group: group, owner: owner})
  end

  step "{string} has scheduled {string} on day {int} of next month",
       %{args: [_group, title, day]} = context do
    schedule(context, title, day)
    context
  end

  step "{string} has scheduled the members-only {string} on day {int} of next month",
       %{args: [_group, title, day]} = context do
    schedule(context, title, day, is_private: true)
    context
  end

  step "{string} has drafted {string} on day {int} of next month",
       %{args: [_group, title, day]} = context do
    schedule(context, title, day, draft: true)
    context
  end

  step "{string} has cancelled {string} on day {int} of next month",
       %{args: [_group, title, day]} = context do
    context |> schedule(title, day) |> Communities.cancel_huddl!(nil, actor: context.owner)
    context
  end

  step "another group has scheduled {string} on day {int} of next month",
       %{args: [title, day]} = context do
    owner = generate(user(role: :user))
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))
    schedule(%{group: group, owner: owner}, title, day)
    context
  end

  step "{string} held {string} last month", %{args: [_group, title]} = context do
    start(context, title, DateTime.new!(%{month(-1) | day: 10}, ~T[12:00:00], "America/New_York"))
    context
  end

  step "{string} has scheduled {string} at 10:30 PM in Phoenix on day {int} of next month",
       %{args: [_group, title, day]} = context do
    start(context, title, DateTime.new!(%{month(1) | day: day}, ~T[22:30:00], "America/Phoenix"))
    context
  end

  step "I open the {string} page at the address of its calendar",
       %{args: [_group]} = context do
    Map.put(
      context,
      :session,
      visit(context.conn, "/groups/#{context.group.slug}?tab=calendar")
    )
  end

  step "I see {string} in its history", %{args: [title]} = context do
    context.session
    |> assert_has("main nav a[aria-current=page]", text: "History")
    |> assert_has("main a", text: title)

    context
  end

  step "the page offers no calendar", context do
    refute_has(context.session, "main nav a", text: "Calendar")
    context
  end

  step "{string} has scheduled {string} in Pago Pago an hour from now",
       %{args: [_group, title]} = context do
    now = DateTime.truncate(DateTime.utc_now(), :second)
    starts_at = now |> DateTime.add(1, :hour) |> DateTime.shift_zone!("Pacific/Pago_Pago")
    Map.put(context, :huddl, start(context, title, starts_at))
  end

  step "{string} held {string} in Tokyo when it was 5:00 PM yesterday in Phoenix",
       %{args: [_group, title]} = context do
    starts_at =
      "America/Phoenix"
      |> DateTime.now!()
      |> DateTime.to_date()
      |> Date.add(-1)
      |> DateTime.new!(~T[17:00:00], "America/Phoenix")
      |> DateTime.shift_zone!("Asia/Tokyo")

    Map.put(context, :huddl, start(context, title, starts_at))
  end

  step "I went to {string}", %{args: [title], current_user: user} = context do
    title |> huddl_named(user) |> hold_rsvp!(user)
    context
  end

  step "I am going to {string}", %{args: [title], current_user: user} = context do
    title |> huddl_named(user) |> Communities.rsvp_huddl!(actor: user)
    context
  end

  step "I have joined {string}", %{args: [_group], current_user: user} = context do
    Communities.join_group!(context.group.id, %{}, actor: user)
    context
  end

  step "I open the calendar on the {string} page", %{args: [_group]} = context do
    open_calendar(context, context.conn)
  end

  step "I open the calendar from New York on the {string} page", %{args: [_group]} = context do
    open_calendar(context, put_connect_params(context.conn, %{"timezone" => "America/New_York"}))
  end

  step "I look for {string} on the calendar from Kiritimati, where it is a day later",
       %{args: [_title]} = context do
    look_from(context, "Pacific/Kiritimati")
  end

  step "I look for {string} on the calendar from Phoenix", %{args: [_title]} = context do
    look_from(context, "America/Phoenix")
  end

  step "I move the calendar to next month", context do
    session =
      context.session
      |> click_link("Next month")
      |> assert_has("main", text: Calendar.strftime(month(1), "%B %Y"))

    %{context | session: session}
  end

  step "I move the calendar to last month", context do
    %{context | session: click_link(context.session, "Previous month")}
  end

  step "I open day {int} of the calendar", %{args: [day]} = context do
    date = Calendar.strftime(%{month(1) | day: day}, "%A, %B %-d, %Y")
    link = "a[aria-label^='Open #{date}']"
    %{context | session: click_link(context.session, link, to_string(day))}
  end

  step "I close the open day", context do
    %{context | session: click_link(context.session, "Close")}
  end

  step "the open day lists {string}", %{args: [title]} = context do
    assert_has(context.session, "[role=dialog] a", text: title)
    context
  end

  step "the open day says {string} starts on the day after on my clock",
       %{args: [title]} = context do
    mine =
      title
      |> huddl_named(context.owner)
      |> Map.fetch!(:starts_at)
      |> DateTime.shift_zone!("America/New_York")
      |> Calendar.strftime("%a %-I:%M %p your time")

    context.session
    |> assert_has("[role=dialog] a", text: title)
    |> assert_has("[role=dialog] a", text: mine)

    context
  end

  step "the calendar has {string} on day {int}", %{args: [title, day]} = context do
    date = Calendar.strftime(%{month(1) | day: day}, "%A, %B %-d, %Y")
    assert_has(context.session, "td[aria-label^='#{date}'] a", text: title)
    context
  end

  step "the calendar does not have {string}", %{args: [title]} = context do
    refute_has(context.session, "main a", text: title)
    context
  end

  step "the calendar counts {int} huddlz in the month", %{args: [count]} = context do
    assert_has(context.session, "span", text: "#{count} huddlz", exact: true)
    context
  end

  step "the calendar says {string} is {string}", %{args: [title, status]} = context do
    assert_has(context.session, "td a[aria-label^='#{title}, #{status},']")
    context
  end

  defp open_calendar(context, conn) do
    session =
      conn
      |> visit("/groups/#{context.group.slug}")
      |> click_link("main nav a", "Calendar")

    Map.put(context, :session, session)
  end

  defp look_from(%{huddl: huddl} = context, time_zone) do
    month = huddl.starts_at |> DateTime.shift_zone!(huddl.time_zone) |> Calendar.strftime("%Y-%m")

    session =
      Phoenix.ConnTest.build_conn()
      |> login(context.current_user)
      |> put_connect_params(%{"timezone" => time_zone})
      |> visit("/groups/#{context.group.slug}?tab=calendar&month=#{month}")

    Map.put(context, :session, session)
  end

  defp schedule(context, title, day, opts \\ []) do
    [
      title: title,
      date: %{month(1) | day: day},
      group_id: context.group.id,
      creator_id: context.owner.id,
      is_private: false,
      actor: context.owner
    ]
    |> Keyword.merge(opts)
    |> huddl()
    |> generate()
  end

  # Seeded, for a start the form would not take.
  defp start(context, title, starts_at) do
    utc = DateTime.shift_zone!(starts_at, "Etc/UTC")

    generate(
      past_huddl(
        title: title,
        group_id: context.group.id,
        creator_id: context.owner.id,
        is_private: false,
        starts_at: utc,
        ends_at: DateTime.add(utc, 1, :hour),
        time_zone: starts_at.time_zone
      )
    )
  end

  defp huddl_named(title, user),
    do: Huddlz.Communities.Huddl |> Ash.read!(actor: user) |> Enum.find(&(&1.title == title))

  defp month(offset),
    do: eastern_today() |> Date.beginning_of_month() |> Date.shift(month: offset)
end
