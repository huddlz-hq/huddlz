defmodule Huddlz.Notifications.Senders.HuddlReminder24hTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Mailer
  alias Huddlz.Notifications.Senders.HuddlReminder24h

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

    huddl =
      generate(
        huddl(
          title: attrs[:title] || "Saturday Soccer",
          group_id: group.id,
          creator_id: owner.id,
          actor: owner
        )
      )

    huddl
  end

  describe "build/2" do
    test "addresses the user with their display name" do
      user = generate(user(display_name: "Sam"))
      huddl = setup_huddl()

      email = HuddlReminder24h.build(user, %{"huddl_id" => huddl.id})

      assert email.html_body =~ "Hi Sam"
      assert email.text_body =~ "Hi Sam"
    end

    test "to and from are correct" do
      user = generate(user())
      huddl = setup_huddl()

      email = HuddlReminder24h.build(user, %{"huddl_id" => huddl.id})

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

      email = HuddlReminder24h.build(user, %{"huddl_id" => huddl.id})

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

      email = HuddlReminder24h.build(user, %{"huddl_id" => huddl.id})

      assert email.html_body =~ "Saturday Soccer"
      assert email.html_body =~ "Reminder Pickup Sports"
      assert email.html_body =~ "/groups/reminder-pickup-sports/huddlz/#{huddl.id}"
    end

    test "attaches an .ics calendar file" do
      user = generate(user())
      huddl = setup_huddl()

      email = HuddlReminder24h.build(user, %{"huddl_id" => huddl.id})

      assert [attachment] = email.attachments
      assert attachment.filename == "huddl.ics"
      assert attachment.content_type == "text/calendar"
      assert attachment.data =~ "BEGIN:VCALENDAR"
    end

    test "includes the unsubscribe footer (activity)" do
      user = generate(user())
      huddl = setup_huddl()

      email = HuddlReminder24h.build(user, %{"huddl_id" => huddl.id})

      assert email.html_body =~ "/unsubscribe/"
      assert email.text_body =~ "Unsubscribe"
    end

    test "html-escapes user-controlled strings in html_body" do
      user = generate(user(display_name: "<script>x</script>"))
      huddl = setup_huddl(%{title: "<img src=x>", group_name: "<b>Boom</b> 24h"})

      email = HuddlReminder24h.build(user, %{"huddl_id" => huddl.id})

      refute email.html_body =~ "<script>"
      refute email.html_body =~ "<img src=x"
      refute email.html_body =~ "<b>Boom"
      assert email.html_body =~ "&lt;script&gt;"
    end
  end
end
