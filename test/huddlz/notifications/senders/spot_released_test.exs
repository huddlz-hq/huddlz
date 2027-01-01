defmodule Huddlz.Notifications.Senders.SpotReleasedTest do
  use Huddlz.DataCase, async: true

  alias Huddlz.Mailer
  alias Huddlz.Notifications.Senders.SpotReleased

  @private %{"closed_huddl" => "Saturday Soccer", "group_name" => "Pickup Sports"}
  @public Map.merge(@private, %{"group_id" => "g1", "group_slug" => "pickup-sports"})

  test "tells the person by name that they no longer have a spot, and why" do
    user = generate(user(display_name: "Sam"))
    email = SpotReleased.build(user, @private)

    assert email.to == [{"", to_string(user.email)}]
    assert email.from == Mailer.from()
    assert email.subject == "Your spot was released: Saturday Soccer"

    for body <- [email.html_body, email.text_body] do
      assert body =~ "Hi Sam"
      assert body =~ "Saturday Soccer"
      assert body =~ "Pickup Sports"
      assert body =~ "no longer signed up"
      assert body =~ "/agenda"
      refute body =~ "unsubscribe"
    end
  end

  test "says when it was, if one date closed" do
    user = generate(user())
    refute SpotReleased.build(user, @private).text_body =~ "When"

    dated =
      Map.merge(@private, %{
        "starts_at_iso" => "2030-05-04T17:00:00Z",
        "time_zone" => "America/New_York"
      })

    assert SpotReleased.build(user, dated).text_body =~ "May 4, 2030"
  end

  test "offers the group only while anyone can join it" do
    user = generate(user())

    assert SpotReleased.build(user, @public).text_body =~ "/groups/pickup-sports"
    refute SpotReleased.build(user, @private).text_body =~ "/groups/"
  end

  test "escapes the display name in HTML and leaks no markup into text" do
    user = generate(user(display_name: "<script>alert(1)</script>"))

    refute SpotReleased.build(user, @public).html_body =~ "<script>"

    sam = generate(user(display_name: "Sam"))
    refute SpotReleased.build(sam, @public).text_body =~ "<"
  end
end
