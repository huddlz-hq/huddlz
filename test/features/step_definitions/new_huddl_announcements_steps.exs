defmodule NewHuddlAnnouncementsSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Huddlz.Generator
  import Huddlz.Test.Helpers.Authentication, only: [login: 2]
  import PhoenixTest

  alias Huddlz.Accounts
  alias Huddlz.Communities
  alias Huddlz.Communities.Huddl

  step "{string} has a member, and an organizer besides its owner", %{args: [name]} = context do
    [owner, organizer, member] = for _ <- 1..3, do: generate(user())

    group =
      generate(group(name: name, owner_id: owner.id, is_public: true, actor: owner))

    for {person, role} <- [{organizer, :organizer}, {member, :member}] do
      generate(group_member(group_id: group.id, user_id: person.id, role: role, actor: owner))
    end

    emails_since()

    Map.merge(context, %{owner: owner, organizer: organizer, member: member, group: group})
  end

  step "the owner schedules a weekly series", context do
    schedule_series(context)
  end

  step "the owner scheduled a weekly series", context do
    context = schedule_series(context)
    emails_since()
    context
  end

  step "the owner extends the series by 3 weeks", context do
    context.conn
    |> login(context.owner)
    |> visit("/groups/#{context.group.slug}/huddlz/#{hd(dates(context)).id}/edit")
    |> click_button("Whole series")
    |> fill_in("Repeat until", with: "2030-10-14", exact: false)
    |> click_button("Save changes")
    |> assert_has("#flash-info", text: "Huddl updated.")

    Map.put(context, :emails, emails_since())
  end

  step "the organizer drafted a huddl", context do
    Map.put(context, :draft, schedule(context, context.organizer, draft: true))
  end

  step "the organizer drafted {string} for 3 weeks from now", %{args: [title]} = context do
    Map.put(context, :draft, schedule(context, context.organizer, title: title, draft: true))
  end

  step "the owner scheduled {string} for 3 weeks from now", %{args: [title]} = context do
    schedule(context, context.owner, title: title)
    Map.put(context, :emails, emails_since())
  end

  step "the owner scheduled {string} for 3 weeks from now, with room for {int} people",
       %{args: [title, room]} = context do
    schedule(context, context.owner, title: title, max_attendees: room)
    Map.put(context, :emails, emails_since())
  end

  step "the organizer RSVPs to {string}", %{args: [title]} = context do
    Communities.rsvp_huddl!(huddl(context, title), actor: context.organizer)
    emails_since()
    context
  end

  step "the member joins the waitlist for {string}", %{args: [title]} = context do
    Communities.join_waitlist_huddl!(huddl(context, title), actor: context.member)
    context
  end

  step "the owner gives up their spot on {string}", %{args: [title]} = context do
    Communities.cancel_rsvp_huddl!(huddl(context, title), actor: context.owner)
    context
  end

  step "the member blocked the owner", context do
    Accounts.block_group_owner!(context.group.id, actor: context.member)
    context
  end

  step "the member chose to hear about new huddlz 2 weeks and 1 day before", context do
    Accounts.choose_times!(context.member, %{coming_up_times: [20_160, 1440]},
      actor: context.member
    )

    context
  end

  step "the owner publishes the draft", context do
    context.conn
    |> login(context.owner)
    |> visit("/groups/#{context.group.slug}/huddlz/#{context.draft.id}")
    |> click_button("Publish huddl")

    Map.put(context, :emails, emails_since())
  end

  step "the member gets one email, about a new huddl that repeats every week", context do
    assert [email] = to(context.emails, context.member)
    assert email.subject == "New huddl in Board Gamers: Catan"
    assert email.text_body =~ "It repeats every week until Sep 23, 2030."
    assert to(context.emails, context.owner) == []
    context
  end

  step "the member's notifications say once that the new huddl repeats every week", context do
    context.conn
    |> login(context.member)
    |> visit("/notifications")
    |> assert_has("*", text: "New in Board Gamers: Catan", exact: true, count: 1)
    |> assert_has("*", text: "Starts Sep 08, 2030, then every week")

    context
  end

  step "the member gets one email, about 3 more dates", context do
    assert [email] = to(context.emails, context.member)
    assert email.subject == "3 more dates in Board Gamers: Catan"
    Map.put(context, :email, email)
  end

  step "that email opens the first of the new dates", context do
    [_, _, _, first_new | _] = dates(context)
    assert context.email.text_body =~ "Sun Sep 29"
    assert context.email.text_body =~ "/huddlz/#{first_new.id}"
    context
  end

  step "the member gets one email, about the new huddl", context do
    assert [%{subject: "New huddl in Board Gamers: Catan"}] = to(context.emails, context.member)
    context
  end

  step "the organizer gets no email", context do
    assert to(context.emails, context.organizer) == []
    context
  end

  step "the {word} hears nothing", %{args: [person]} = context do
    {context, emails} = latest(context)
    assert to(emails, person(context, person)) == []
    context
  end

  step "the owner, who is going, hears nothing", context do
    {context, emails} = latest(context)
    assert to(emails, context.owner) == []
    context
  end

  step "the {word} gets one email, saying {string} is coming up",
       %{args: [person, title]} = context do
    {context, emails} = latest(context)
    assert [email] = to(emails, person(context, person))
    assert email.subject == "Coming up in Board Gamers: #{title}"
    context
  end

  defp schedule_series(context) do
    context.conn
    |> login(context.owner)
    |> visit("/groups/#{context.group.slug}/huddlz/new")
    |> fill_in("Title", with: "Catan")
    |> choose("Online")
    |> fill_in("Online link", with: "https://example.com/catan")
    |> fill_in("Date", with: "2030-09-08")
    |> fill_in("Start time", with: "18:00")
    |> check("Recurring huddl")
    |> select("Frequency", option: "Weekly")
    |> fill_in("Repeat until", with: "2030-09-23")
    |> click_button("Schedule huddl")
    |> assert_path("/groups/#{context.group.slug}/huddlz/*")

    Map.put(context, :emails, emails_since())
  end

  defp schedule(context, creator, opts \\ []) do
    [
      title: "Catan",
      group_id: context.group.id,
      date: Date.add(eastern_today(), 21),
      actor: creator
    ]
    |> Keyword.merge(opts)
    |> huddl()
    |> generate()
  end

  defp huddl(context, title), do: Enum.find(dates(context), &(to_string(&1.title) == title))

  defp person(context, name), do: Map.fetch!(context, String.to_existing_atom(name))

  # What arrived since reminders last went out.
  defp latest(context) do
    emails = context.emails ++ emails_since()
    {Map.put(context, :emails, emails), emails}
  end

  defp dates(context) do
    Huddl |> Ash.read!(actor: context.owner) |> Enum.sort_by(& &1.starts_at, DateTime)
  end

  defp to(emails, person), do: Enum.filter(emails, &(&1.to == [{"", to_string(person.email)}]))

  # Everything sent since the last look, once the series' later dates exist.
  defp emails_since do
    Oban.drain_queue(queue: :default)
    Oban.drain_queue(queue: :notifications)
    received([])
  end

  defp received(emails) do
    receive do
      {:email, email} -> received([email | emails])
    after
      0 -> emails
    end
  end
end
