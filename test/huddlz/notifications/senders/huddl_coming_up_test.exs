defmodule Huddlz.Notifications.Senders.HuddlComingUpTest do
  use ExUnit.Case, async: true

  alias Huddlz.Accounts.User
  alias Huddlz.Mailer
  alias Huddlz.Notifications
  alias Huddlz.Notifications.Senders.HuddlComingUp

  @user %User{
    id: "7d1c3f0e-0000-4000-8000-000000000009",
    email: "sam@example.com",
    display_name: "Sam <script>x</script>"
  }
  @payload %{
    "huddl_id" => "7d1c3f0e-0000-4000-8000-000000000001",
    "huddl_title" => "Board Games",
    "group_name" => "Portland Players",
    "group_slug" => "portland-players",
    "starts_at_iso" => "2027-01-15T23:00:00Z",
    "ends_at_iso" => "2027-01-16T01:00:00Z",
    "time_zone" => "America/New_York",
    "event_type" => "in_person",
    "physical_location" => "1 Main St",
    "minutes_before" => 10_080
  }

  test "asks for an RSVP and says when and where the huddl is" do
    email = HuddlComingUp.build(@user, @payload)

    assert email.to == [{"", "sam@example.com"}]
    assert email.from == Mailer.from()
    assert email.subject == "Coming up in Portland Players: Board Games"
    assert email.text_body =~ "is coming up and you haven't RSVPd"
    assert email.text_body =~ "1 Main St"
    assert email.text_body =~ "/groups/portland-players/huddlz/#{@payload["huddl_id"]}"
    assert email.attachments == []

    assert email.html_body =~ "Hi Sam &lt;script&gt;"
    refute email.html_body =~ "<script>"
    refute email.text_body =~ "<strong"
  end

  test "the unsubscribe link stops this time and leaves the announcement" do
    [_, token] =
      Regex.run(~r{/unsubscribe/(\S+)}, HuddlComingUp.build(@user, @payload).text_body)

    assert Notifications.verify_unsubscribe_token(token) ==
             {:ok, {@user.id, {:huddl_coming_up, 10_080}}}
  end
end
