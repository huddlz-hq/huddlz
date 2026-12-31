defmodule AttendeeLimitChangesSteps do
  use Cucumber.StepDefinition

  import ExUnit.Assertions
  import Huddlz.Generator
  import Huddlz.Test.Helpers.Authentication, only: [login: 2]
  import PhoenixTest

  alias Huddlz.Communities

  step "someone is going to a full huddl and someone else is on its waitlist", context do
    [owner, going, waiting] = for _ <- 1..3, do: generate(user())
    group = generate(group(owner_id: owner.id, is_public: true, actor: owner))

    # Whoever schedules a huddl is going to it, so two spots leave room for one more.
    huddl =
      generate(huddl(title: "Catan", group_id: group.id, max_attendees: 2, actor: owner))

    Communities.rsvp_huddl!(huddl, actor: going)
    Communities.join_waitlist_huddl!(huddl, actor: waiting)
    emails_since()

    Map.merge(context, %{owner: owner, going: going, waiting: waiting, group: group, huddl: huddl})
  end

  step "the organizer raises the limit", context do
    save(context, &fill_in(&1, "Max attendees", with: "10", exact: false))
  end

  step "the organizer raises the limit and changes the start time", context do
    save(context, fn session ->
      session
      |> fill_in("Max attendees", with: "10", exact: false)
      |> fill_in("Start time", with: "19:00", exact: false)
    end)
  end

  step "the person who was waiting gets one email, saying they're in", context do
    assert [%{subject: "You're in: Catan"}] = to(context.emails, context.waiting)
    context
  end

  step "the person who was going gets no email", context do
    assert to(context.emails, context.going) == []
    context
  end

  step "the person who was going gets one email, saying the start time and the limit changed",
       context do
    assert [%{subject: "Updated: Catan"} = email] = to(context.emails, context.going)
    assert email.text_body =~ "the start time"
    assert email.text_body =~ "the capacity"
    context
  end

  defp save(context, edit) do
    context.conn
    |> login(context.owner)
    |> visit("/groups/#{context.group.slug}/huddlz/#{context.huddl.id}/edit")
    |> edit.()
    |> click_button("Save changes")
    |> assert_has("#flash-info", text: "Huddl updated successfully!")

    Map.put(context, :emails, emails_since())
  end

  defp to(emails, person), do: Enum.filter(emails, &(&1.to == [{"", to_string(person.email)}]))

  defp emails_since do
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
