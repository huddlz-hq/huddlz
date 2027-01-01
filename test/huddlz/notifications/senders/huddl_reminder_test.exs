defmodule Huddlz.Notifications.Senders.HuddlReminderTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Mailer
  alias Huddlz.Notifications.Senders.HuddlReminder

  defp payload(huddl, minutes \\ 1440),
    do: %{"huddl_id" => huddl.id, "minutes_before" => minutes}

  defp setup_huddl(attrs \\ %{}) do
    owner = generate(user(role: :user))

    group =
      generate(
        group(
          name: attrs[:group_name] || "Reminder Pickup Sports",
          slug: attrs[:group_slug] || "reminder-pickup-sports",
          is_public: true,
          owner_id: owner.id,
          actor: owner
        )
      )

    online =
      if link = attrs[:virtual_link], do: [event_type: :virtual, virtual_link: link], else: []

    generate(
      huddl(
        [
          title: attrs[:title] || "Saturday Soccer",
          group_id: group.id,
          creator_id: owner.id,
          actor: owner
        ] ++ online
      )
    )
  end

  defp starting_in(huddl, minutes),
    do: Ash.Seed.update!(huddl, %{starts_at: DateTime.add(DateTime.utc_now(), minutes, :minute)})

  describe "build/2" do
    test "addresses the user with their display name" do
      user = generate(user(display_name: "Sam"))
      huddl = setup_huddl()

      email = HuddlReminder.build(user, payload(huddl))

      assert email.html_body =~ "Hi Sam"
      assert email.text_body =~ "Hi Sam"
    end

    test "to and from are correct" do
      user = generate(user())
      huddl = setup_huddl()

      email = HuddlReminder.build(user, payload(huddl))

      assert email.to == [{"", to_string(user.email)}]
      assert email.from == Mailer.from()
    end

    test "subject names the huddl and frames it as tomorrow" do
      user = generate(user())
      tomorrow = DateTime.new!(Date.add(eastern_today(), 1), ~T[14:00:00], "America/New_York")

      huddl =
        Ash.Seed.update!(setup_huddl(%{title: "Saturday Soccer"}), %{
          starts_at: DateTime.shift_zone!(tomorrow, "Etc/UTC"),
          time_zone: "America/New_York"
        })

      email = HuddlReminder.build(user, payload(huddl))

      assert email.subject == "Tomorrow: Saturday Soccer"
    end

    test "body links to the huddl and names the group" do
      user = generate(user())

      huddl =
        setup_huddl(%{
          title: "Saturday Soccer",
          group_name: "Reminder Pickup Sports",
          group_slug: "reminder-pickup-sports"
        })

      email = HuddlReminder.build(user, payload(huddl))

      assert email.html_body =~ "Saturday Soccer"
      assert email.html_body =~ "Reminder Pickup Sports"
      assert email.html_body =~ "/groups/reminder-pickup-sports/huddlz/#{huddl.id}"
    end

    test "attaches an .ics calendar file" do
      user = generate(user())
      huddl = setup_huddl()

      email = HuddlReminder.build(user, payload(huddl))

      assert [attachment] = email.attachments
      assert attachment.filename == "huddl.ics"
      assert attachment.content_type == "text/calendar"
      assert attachment.data =~ "BEGIN:VCALENDAR"
    end

    test "past tomorrow it goes by the date" do
      user = generate(user())
      huddl = Ash.Seed.update!(setup_huddl(), %{starts_at: ~U[2030-03-14 16:00:00Z]})

      email = HuddlReminder.build(user, payload(huddl, 10_080))

      assert email.subject == "Thu Mar 14: Saturday Soccer"
      assert email.text_body =~ "starts on Thu Mar 14."
    end

    test "in the last two hours it is starting soon" do
      user = generate(user())
      huddl = starting_in(setup_huddl(), 60)

      email = HuddlReminder.build(user, payload(huddl, 60))

      assert email.subject == "Starting soon: Saturday Soccer"
      assert email.text_body =~ "starts soon."
      refute email.text_body =~ "Join the call"
    end

    test "the button is the call itself once it is starting soon" do
      user = generate(user())
      link = "https://meet.example.com/abc-xyz"
      huddl = setup_huddl(%{virtual_link: link})
      Huddlz.Communities.rsvp_huddl!(huddl, actor: user)

      refute HuddlReminder.build(user, payload(starting_in(huddl, 300), 300)).text_body =~
               "Join the call"

      assert HuddlReminder.build(user, payload(starting_in(huddl, 60), 60)).text_body =~
               "Join the call: #{link}"
    end

    test "the unsubscribe link stops this time and no other" do
      user = generate(user())
      email = HuddlReminder.build(user, payload(setup_huddl(), 300))
      [_, token] = Regex.run(~r{/unsubscribe/(\S+)}, email.text_body)

      assert Huddlz.Notifications.verify_unsubscribe_token(token) ==
               {:ok, {user.id, {:huddl_reminder, 300}}}
    end

    test "includes the unsubscribe footer (activity)" do
      user = generate(user())
      huddl = setup_huddl()

      email = HuddlReminder.build(user, payload(huddl))

      assert email.html_body =~ "/unsubscribe/"
      assert email.text_body =~ "Unsubscribe"
    end

    test "html-escapes user-controlled strings in html_body" do
      user = generate(user(display_name: "<script>x</script>"))
      huddl = setup_huddl(%{title: "<img src=x>", group_name: "<b>Boom</b> 24h"})

      email = HuddlReminder.build(user, payload(huddl))

      refute email.html_body =~ "<script>"
      refute email.html_body =~ "<img src=x"
      refute email.html_body =~ "<b>Boom"
      assert email.html_body =~ "&lt;script&gt;"
    end
  end
end
