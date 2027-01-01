defmodule NotificationAccessSteps do
  use Cucumber.StepDefinition

  import Ecto.Query, only: [from: 2]
  import ExUnit.Assertions
  import Huddlz.Generator
  import PhoenixTest, only: [check: 2, click_button: 2, visit: 2]

  require Ash.Query

  alias Huddlz.Accounts.User
  alias Huddlz.Communities
  alias Huddlz.Communities.{Group, GroupMember, Huddl, HuddlAttendee}
  alias Huddlz.Communities.Workers.RegenerateRecurringSeries
  alias Huddlz.Notifications
  alias Huddlz.Notifications.DateTimeFormatter
  alias Huddlz.Test.Helpers.Authentication
  alias Huddlz.Test.Helpers.HuddlTime

  @update_triggers ["huddl_updated", "huddl_series_updated"]

  # ===== Arranging and acting =====

  step "the owner makes {string} members-only", %{args: [title]} = context do
    huddl = find_huddl(title)
    Communities.update_huddl!(huddl, %{is_private: true}, actor: owner_of(huddl))
    context
  end

  step "the owner makes {string} members-only and renames it to {string}",
       %{args: [title, new_title]} = context do
    huddl = find_huddl(title)

    Communities.update_huddl!(huddl, %{is_private: true, title: new_title},
      actor: owner_of(huddl)
    )

    context
  end

  step "the owner renames {string} to {string}", %{args: [title, new_title]} = context do
    huddl = find_huddl(title)
    Communities.update_huddl!(huddl, %{title: new_title}, actor: owner_of(huddl))
    context
  end

  step "the owner makes {string} private", %{args: [group_name]} = context do
    group = find_group(group_name)

    group
    |> Ash.Changeset.for_update(:update_details, %{is_public: false}, actor: group.owner)
    |> Ash.update!()

    context
  end

  step "the owner makes {string} private and renames it to {string}",
       %{args: [group_name, new_name]} = context do
    group = find_group(group_name)

    group
    |> Ash.Changeset.for_update(:update_details, %{is_public: false, name: new_name},
      actor: group.owner
    )
    |> Ash.update!()

    context
  end

  step "the owner publishes {string}", %{args: [title]} = context do
    huddl = find_huddl(title)
    Communities.publish_huddl!(huddl, actor: owner_of(huddl))
    context
  end

  step "the owner has the edit page for {string} open", %{args: [title]} = context do
    huddl = Ash.load!(find_huddl(title), [group: :owner], authorize?: false)

    page =
      context.conn
      |> Authentication.login(huddl.group.owner)
      |> visit("/groups/#{huddl.group.slug}/huddlz/#{huddl.id}/edit")

    Map.put(context, :page_left_open, page)
  end

  step "the owner makes the huddl members-only from the edit page they left open", context do
    context.page_left_open |> check("Members only") |> click_button("Save changes")
    context
  end

  step "{string} RSVPs to {string}", %{args: [email, title]} = context do
    Communities.rsvp_huddl!(find_huddl(title), actor: find_user(email))
    context
  end

  step "{string} still holds a spot on {string}", %{args: [email, title]} = context do
    user = find_user(email)
    huddl = find_huddl(title)

    # Model a spot kept before privacy edits and membership changes released it.
    if attendances(huddl, user) == [] do
      Ash.Seed.seed!(HuddlAttendee, %{huddl_id: huddl.id, user_id: user.id})
    end

    context
  end

  step "a weekly series {string} exists in {string}", %{args: [title, group_name]} = context do
    group = find_group(group_name)
    weekly_series(title, group, group.owner)
    Oban.drain_queue(queue: :default)
    context
  end

  step "{string} drafted a huddl {string} in {string}",
       %{args: [email, title, group_name]} = context do
    generate(
      huddl(
        title: title,
        group_id: find_group(group_name).id,
        actor: find_user(email),
        event_type: :virtual,
        virtual_link: "https://meet.example.com/#{System.unique_integer([:positive])}",
        draft: true
      )
    )

    context
  end

  step "{string} drafted a weekly series {string} in {string}",
       %{args: [email, title, group_name]} = context do
    weekly_series(title, find_group(group_name), find_user(email), draft: true)
    Oban.drain_queue(queue: :default)
    context
  end

  step "{string} RSVPs to the next date of {string}", %{args: [email, title]} = context do
    Communities.rsvp_huddl!(find_huddl(title), actor: find_user(email))
    context
  end

  step "{string} RSVPs to the second date of {string}", %{args: [email, title]} = context do
    Communities.rsvp_huddl!(second_date(title), actor: find_user(email))
    context
  end

  step "the owner makes the second date of {string} members-only", %{args: [title]} = context do
    huddl = second_date(title)
    Communities.update_huddl!(huddl, %{is_private: true}, actor: owner_of(huddl))
    context
  end

  step "the owner cancels the second date of {string}", %{args: [title]} = context do
    huddl = second_date(title)
    Communities.cancel_huddl!(huddl, nil, actor: owner_of(huddl))
    context
  end

  step "{string} ended a day ago and suggestions to join go out", %{args: [title]} = context do
    ended_at = DateTime.add(DateTime.utc_now(), -25, :hour)

    title
    |> find_huddl()
    |> Ash.Seed.update!(%{starts_at: DateTime.add(ended_at, -1, :hour), ends_at: ended_at})

    Huddlz.ObanTriggers.run!(Huddl, :suggest_joining)
    context
  end

  step "the owner renames the whole {string} series to {string}",
       %{args: [title, new_title]} = context do
    huddl = find_huddl(title)
    last = title |> series(huddl.group_id) |> List.last()

    Communities.update_huddl!(
      huddl,
      %{
        title: new_title,
        edit_type: "all",
        frequency: "weekly",
        repeat_until: last.starts_at |> DateTime.shift_zone!(last.time_zone) |> DateTime.to_date()
      },
      actor: owner_of(huddl)
    )

    context
  end

  step "the owner cancels {string} because {string}", %{args: [title, reason]} = context do
    huddl = find_huddl(title)
    Communities.cancel_huddl!(huddl, reason, actor: owner_of(huddl))
    context
  end

  step "{string} is {int} {word} away", %{args: [title, count, unit]} = context do
    pass_time(context, title, count, unit)
  end

  step "reminders go out", context do
    Huddlz.ObanTriggers.run!(Huddl, :send_reminders)
    Map.put(context, :emails, [])
  end

  step "{string} is {int} {word} away and reminders go out",
       %{args: [title, count, unit]} = context do
    context = pass_time(context, title, count, unit)
    Huddlz.ObanTriggers.run!(Huddl, :send_reminders)
    Map.put(context, :emails, [])
  end

  step "{string} chose to be reminded {int} week, {int} hours and {int} hour before",
       %{args: [email, weeks, hours, hour]} = context do
    choose_reminders(email, [weeks * 10_080, hours * 60, hour * 60])
    context
  end

  step "{string} chose to be reminded {int} minutes and {int} hour before",
       %{args: [email, minutes, hours]} = context do
    choose_reminders(email, [minutes, hours * 60])
    context
  end

  step "{string} chose to be reminded {int} day and {int} hour before",
       %{args: [email, days, hours]} = context do
    choose_reminders(email, [days * 1440, hours * 60])
    context
  end

  step "{string} follows the link in that reminder to stop getting it",
       %{args: [email]} = context do
    context = deliver_queued(context)
    [%{text_body: body}] = emails(context, email, ["Tomorrow: ", "Starting soon: "])
    [path] = Regex.run(~r{/unsubscribe/\S+}, body)

    session = Phoenix.ConnTest.build_conn() |> visit(path) |> click_button("Unsubscribe")
    Map.put(context, :session, session)
  end

  step "they are told they won't get {string}", %{args: [label]} = context do
    PhoenixTest.assert_has(context.session, "p", text: "won't get “#{label}” emails any more")
    context
  end

  step "the owner moves {string} an hour later", %{args: [title]} = context do
    context = deliver_queued(context)
    move_an_hour_later(find_huddl(title), find_huddl(title))
    context
  end

  step "the owner opens {string} to edit it", %{args: [title]} = context do
    Map.put(context, :opened_huddl, find_huddl(title))
  end

  step "the owner moves it an hour later from the page they have open", context do
    context = deliver_queued(context)
    move_an_hour_later(context.opened_huddl, find_huddl(to_string(context.opened_huddl.title)))
    context
  end

  step "the bell shows {string} one unread notification, {string}",
       %{args: [email, title]} = context do
    context.conn
    |> Authentication.login(find_user(email))
    |> visit("/notifications")
    |> PhoenixTest.assert_has(".filters .chip", text: "Inbox 1 unread")
    |> PhoenixTest.assert_has("[aria-label='Mark #{title} as read']")

    context
  end

  step "{string} gives up their spot on {string}", %{args: [email, title]} = context do
    Communities.cancel_rsvp_huddl!(find_huddl(title), actor: find_user(email))
    context
  end

  step "{string} scheduled a weekly series {string} in {string} whose dates cannot be generated",
       %{args: [email, title, group_name]} = context do
    source = weekly_series(title, find_group(group_name), find_user(email))

    # A series whose first huddl has lost what its later dates must copy.
    Huddlz.Repo.update_all(
      from(h in "huddlz", where: h.id == type(^source.id, Ecto.UUID)),
      set: [virtual_link: nil]
    )

    context
  end

  step "the owner makes {string} a member again in {string}",
       %{args: [email, group_name]} = context do
    group = find_group(group_name)
    user = find_user(email)

    GroupMember
    |> Ash.Query.filter(group_id == ^group.id and user_id == ^user.id)
    |> Ash.read_one!(authorize?: false)
    |> Communities.change_member_role!(:member, actor: group.owner)

    context
  end

  step "the last attempt to generate the dates of {string} fails", %{args: [title]} = context do
    job = %Oban.Job{args: %{"huddl_id" => find_huddl(title).id}, attempt: 3, max_attempts: 3}

    assert_raise Ash.Error.Invalid, fn -> RegenerateRecurringSeries.perform(job) end
    context
  end

  # ===== Outcomes =====

  step "{string} is not told about any update to a huddl", %{args: [email]} = context do
    context = deliver_queued(context)

    assert notifications(email, @update_triggers) == []
    assert emails(context, email, ["Updated: ", "Recurring series updated: "]) == []
    context
  end

  step "{string} is not emailed about any update to a huddl", %{args: [email]} = context do
    context = deliver_queued(context)

    assert emails(context, email, ["Updated: ", "Recurring series updated: "]) == []
    context
  end

  step "{string} is told that {string} was updated", %{args: [email, title]} = context do
    context = deliver_queued(context)

    assert "Updated: #{title}" in titles(email, @update_triggers)
    assert "Updated: #{title}" in subjects(context, email)
    context
  end

  step "{string} is told that the {string} series was updated",
       %{args: [email, title]} = context do
    context = deliver_queued(context)

    assert "Series updated: #{title}" in titles(email, @update_triggers)
    assert "Recurring series updated: #{title}" in subjects(context, email)
    context
  end

  step "{string} is not told about any cancelled huddl", %{args: [email]} = context do
    context = deliver_queued(context)

    assert notifications(email, ["huddl_cancelled"]) == []
    assert emails(context, email, ["Cancelled: "]) == []
    context
  end

  step "{string} is told that {string} was cancelled because {string}",
       %{args: [email, title, reason]} = context do
    context = deliver_queued(context)

    assert [notification] = notifications(email, ["huddl_cancelled"])
    assert notification.title == "Cancelled: #{title}"
    assert notification.description == reason

    assert [sent] = emails(context, email, ["Cancelled: #{title}"])
    assert sent.text_body =~ reason
    Map.put(context, :that_email, sent)
  end

  step "that email sends them to all huddlz and not to the closed group", context do
    refute context.that_email.text_body =~ "/groups/"
    assert context.that_email.text_body =~ "/discover"
    context
  end

  step "{string} is told their spot at {string} was released",
       %{args: [email, title]} = context do
    {context, _sent} = assert_told_of_release(context, email, title)
    context
  end

  step "{string} is told their spot on the second date of {string} was released",
       %{args: [email, title]} = context do
    huddl = second_date(title)
    {context, sent} = assert_told_of_release(context, email, title)

    assert sent.text_body =~
             DateTimeFormatter.format_starts_at_iso(
               DateTime.to_iso8601(huddl.starts_at),
               huddl.time_zone
             )

    context
  end

  step "nothing {string} is told mentions {string}", %{args: [email, words]} = context do
    context = deliver_queued(context)
    told = Notifications.list_for_user!(actor: find_user(email), page: false)

    refute inspect(Enum.map(told, &{&1.title, &1.description, &1.payload})) =~ words
    refute inspect(emails(context, email, [""])) =~ words
    context
  end

  step "{string} is not told that any spot was released", %{args: [email]} = context do
    context = deliver_queued(context)

    assert notifications(email, ["spot_released"]) == []
    assert emails(context, email, ["Your spot was released: "]) == []
    context
  end

  step "{string} gets no reminder about any huddl", %{args: [email]} = context do
    context = deliver_queued(context)

    assert notifications(email, ["huddl_reminder_24h", "huddl_reminder_1h"]) == []
    assert reminders(context, email) == []
    context
  end

  step "{string} is emailed no reminders", %{args: [email]} = context do
    context = deliver_queued(context)

    assert reminders(context, email) == []
    context
  end

  step "{string} is emailed these reminders:", %{args: [email]} = context do
    context = deliver_queued(context)

    assert context |> reminders(email) |> Enum.map(&without_date/1) ==
             List.flatten(context.datatable.raw)

    context
  end

  step "{string} is told {string} was updated, with a calendar entry",
       %{args: [email, title]} = context do
    context = deliver_queued(context)

    assert [%{attachments: [%{content_type: "text/calendar"}]}] =
             emails(context, email, ["Updated: #{title}"])

    context
  end

  step "{string} is told {string} was updated, without a calendar entry",
       %{args: [email, title]} = context do
    context = deliver_queued(context)

    assert [%{attachments: []} = sent] = emails(context, email, ["Updated: #{title}"])
    refute sent.text_body =~ "calendar"
    context
  end

  step "{string} is emailed a confirmation of their RSVP to {string}",
       %{args: [email, title]} = context do
    context = deliver_queued(context)

    assert "You're going to #{title}" in subjects(context, email)
    context
  end

  step "{string} is emailed a reminder that {string} is tomorrow",
       %{args: [email, title]} = context do
    context = deliver_queued(context)

    assert "Tomorrow: #{title}" in subjects(context, email)
    context
  end

  step "{string} is emailed a reminder that {string} is starting soon",
       %{args: [email, title]} = context do
    context = deliver_queued(context)

    assert "Starting soon: #{title}" in subjects(context, email)
    context
  end

  step "{string} is emailed that they got a spot at {string}",
       %{args: [email, title]} = context do
    context = deliver_queued(context)

    assert "You're in: #{title}" in subjects(context, email)
    context
  end

  step "{string} is told that the dates of {string} need attention",
       %{args: [email, title]} = context do
    context = deliver_queued(context)

    assert "Recurring dates need attention: #{title}" in titles(email, [
             "recurring_huddl_generation_failed"
           ])

    assert "Recurring dates need attention: #{title}" in subjects(context, email)
    context
  end

  step "{string} is not told that any huddl's dates need attention",
       %{args: [email]} = context do
    context = deliver_queued(context)

    assert notifications(email, ["recurring_huddl_generation_failed"]) == []
    assert emails(context, email, ["Recurring dates need attention: "]) == []
    context
  end

  # ===== Helpers =====

  defp weekly_series(title, group, creator, opts \\ []) do
    generate(
      huddl(
        title: title,
        group_id: group.id,
        actor: creator,
        draft: Keyword.get(opts, :draft, false),
        is_private: false,
        event_type: :virtual,
        virtual_link: "https://meet.example.com/#{System.unique_integer([:positive])}",
        date: Date.add(eastern_today(), 2),
        start_time: ~T[18:00:00],
        duration_minutes: 60,
        is_recurring: true,
        frequency: "weekly",
        repeat_until: Date.add(eastern_today(), 16)
      )
    )
  end

  # `opened` is the huddl as the page has it, which can be older than `current`.
  defp move_an_hour_later(opened, current) do
    local = DateTime.shift_zone!(current.starts_at, current.time_zone)

    Communities.update_huddl!(
      opened,
      %{
        date: DateTime.to_date(local),
        start_time: local |> DateTime.to_time() |> Time.add(1, :hour) |> Time.truncate(:second),
        duration_minutes: 60
      },
      actor: owner_of(opened)
    )
  end

  defp choose_reminders(email, times) do
    user = find_user(email)
    Huddlz.Accounts.choose_times!(user, %{reminder_times: times}, actor: user)
  end

  # Whatever was on its way has arrived by then.
  defp pass_time(context, title, count, unit) do
    context = deliver_queued(context)
    title |> find_huddl() |> HuddlTime.arrive(HuddlTime.minutes(count, unit))
    # The same email twice within a minute is taken for an accident.
    Huddlz.Repo.update_all(Oban.Job, set: [inserted_at: ~U[2020-01-01 00:00:00.000000Z]])
    context
  end

  defp assert_told_of_release(context, email, title) do
    context = deliver_queued(context)

    assert titles(email, ["spot_released"]) == ["Your spot was released: #{title}"]
    assert [sent] = emails(context, email, ["Your spot was released: "])
    assert sent.subject == "Your spot was released: #{title}"
    {context, sent}
  end

  # Delivers everything queued and keeps every email sent so far in the scenario.
  defp deliver_queued(context) do
    Oban.drain_queue(queue: :notifications)

    sent =
      Stream.repeatedly(fn ->
        receive do
          {:email, sent} -> sent
        after
          0 -> nil
        end
      end)
      |> Enum.take_while(& &1)

    Map.update(context, :delivered_emails, sent, &(&1 ++ sent))
  end

  defp emails(context, email, subject_prefixes) do
    Enum.filter(context.delivered_emails, fn sent ->
      Enum.any?(sent.to, fn {_name, to} -> to == email end) and
        String.starts_with?(sent.subject, subject_prefixes)
    end)
  end

  defp reminders(context, email) do
    for %{subject: subject} <- emails(context, email, [""]),
        subject =~ ~r/^(Today|Tomorrow|Starting soon|\w{3} \w{3} \d+): /,
        do: subject
  end

  defp without_date(subject), do: String.replace(subject, ~r/^\w{3} \w{3} \d+: /, "(its date): ")

  defp subjects(context, email), do: context |> emails(email, [""]) |> Enum.map(& &1.subject)

  defp notifications(email, triggers) do
    [actor: find_user(email), page: [limit: 100]]
    |> Notifications.list_for_user!()
    |> Map.fetch!(:results)
    |> Enum.filter(&(&1.trigger in triggers))
  end

  defp titles(email, triggers), do: email |> notifications(triggers) |> Enum.map(& &1.title)

  defp attendances(huddl, user) do
    HuddlAttendee
    |> Ash.Query.filter(huddl_id == ^huddl.id and user_id == ^user.id)
    |> Ash.read!(authorize?: false)
  end

  defp owner_of(huddl) do
    Ash.load!(huddl, [group: :owner], authorize?: false).group.owner
  end

  defp find_user(email) do
    User |> Ash.Query.filter(email == ^email) |> Ash.read_one!(authorize?: false)
  end

  defp find_group(name) do
    Group
    |> Ash.Query.filter(name == ^name)
    |> Ash.Query.load(:owner)
    |> Ash.read_one!(authorize?: false)
  end

  # The next date when the title names a series. Members-only huddlz and
  # drafts are found too, which the public read would leave out.
  defp find_huddl(title) do
    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(title == ^title)
    |> Ash.Query.sort(starts_at: :asc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(authorize?: false)
  end

  defp second_date(title) do
    [_first, second | _later] = series(title, find_huddl(title).group_id)
    second
  end

  defp series(title, group_id) do
    Huddl
    |> Ash.Query.for_read(:read_for_group_lifecycle)
    |> Ash.Query.filter(title == ^title and group_id == ^group_id)
    |> Ash.Query.sort(starts_at: :asc)
    |> Ash.read!(authorize?: false)
  end
end
