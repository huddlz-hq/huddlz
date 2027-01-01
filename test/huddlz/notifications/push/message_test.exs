defmodule Huddlz.Notifications.Push.MessageTest do
  use ExUnit.Case, async: true

  alias Huddlz.Notifications.Push.Message
  alias Huddlz.Notifications.Triggers

  @huddl %{
    "huddl_id" => "7d1c3f0e-0000-4000-8000-000000000001",
    "huddl_title" => "Board Games",
    "group_name" => "Portland Players",
    "group_slug" => "portland-players",
    "starts_at_iso" => "2027-01-15T23:00:00Z",
    "time_zone" => "America/New_York"
  }
  @group %{
    "group_id" => "7d1c3f0e-0000-4000-8000-000000000002",
    "group_name" => "Portland Players",
    "group_slug" => "portland-players"
  }

  describe "words" do
    test "reminders say how soon, and when in the huddl's own time" do
      assert %{title: "Tomorrow: Board Games", body: body} =
               Message.build({:huddl_reminder, 1440}, @huddl, ~U[2027-01-14 23:05:00Z])

      assert body == "Fri Jan 15, 2027 at 6:00 PM EST · Portland Players"

      assert Message.build({:huddl_reminder, 60}, @huddl, ~U[2027-01-15 22:05:00Z]).title ==
               "Starting soon: Board Games"

      assert Message.build({:huddl_reminder, 10_080}, @huddl, ~U[2027-01-08 23:05:00Z]).title ==
               "Fri Jan 15: Board Games"
    end

    test "a reminder of a huddl later the same day does not call it tomorrow" do
      # Already the 16th in UTC, still the 15th where the huddl is.
      late = %{@huddl | "starts_at_iso" => "2027-01-16T01:00:00Z"}

      assert Message.build({:huddl_reminder, 480}, late, ~U[2027-01-15 17:00:00Z]).title ==
               "Today: Board Games"
    end

    test "a promotion from the waitlist says the person has a spot" do
      message = Message.build(:waitlist_promoted, @huddl)

      assert message.title == "You're in: Board Games"
      assert message.body =~ "A spot opened up. Fri Jan 15, 2027"
    end

    test "a cancellation gives the organizer's reason, or else which date is off" do
      reasoned = Map.put(@huddl, "cancellation_reason", "The venue flooded.")

      assert Message.build(:huddl_cancelled, reasoned).body == "The venue flooded."
      assert Message.build(:huddl_cancelled, @huddl).body =~ "Fri Jan 15, 2027"
    end

    test "a new series says how often it repeats, and added dates say how many" do
      series = Map.put(@huddl, "repeats", "weekly")

      assert Message.build(:huddl_new, series).body ==
               "Fri Jan 15, 2027 at 6:00 PM EST · every week · Portland Players"

      assert Message.build(:huddl_new, Map.put(@huddl, "more_dates", 8)).title ==
               "8 more dates in Portland Players: Board Games"
    end

    test "with nothing to add, the group is the heading and the news is the sentence" do
      joined = Map.put(@group, "joiner_display_name", "Theo")

      assert %{title: "Portland Players", body: "Theo joined Portland Players"} =
               Message.build(:group_member_joined, joined)

      assert %{title: "huddlz", body: "Account role changed to admin"} =
               Message.build(:account_role_changed, %{"new_role" => "admin"})
    end

    test "a long reason is cut short enough for Apple to take" do
      long = Map.put(@huddl, "cancellation_reason", String.duplicate("é", 5_000))

      assert String.length(Message.build(:huddl_cancelled, long).body) == 300
    end

    test "every trigger has a title and a body, even with an empty payload" do
      for {trigger, _entry} <- Triggers.by_push([:always, :on, :off]) do
        message = Message.build(trigger, %{})
        assert message.title != "" and message.body != "", "#{trigger} is missing words"
      end
    end
  end

  describe "opens" do
    test "a huddl, when that is what it is about" do
      assert Message.build(:huddl_updated, Map.put(@huddl, "changed_fields", ["title"])).opens ==
               %{huddl_id: @huddl["huddl_id"]}
    end

    test "a group, when that is what it is about" do
      assert Message.build(:group_member_added, @group).opens == %{group_id: @group["group_id"]}

      suggestion = Map.merge(@huddl, @group)

      assert Message.build(:group_join_suggestion, suggestion).opens ==
               %{group_id: @group["group_id"]}
    end

    test "the website, for what the app has no page for" do
      invitation = Map.put(@group, "invitation_id", "7d1c3f0e-0000-4000-8000-000000000003")

      assert %{url: "http" <> _ = url} = Message.build(:group_invitation, invitation).opens
      assert URI.parse(url).path != "/"
    end

    test "nothing, when the person can no longer open it" do
      assert Message.build(:group_member_removed, @group).opens == %{}
      assert Message.build(:group_archived, @group).opens == %{}
    end
  end

  test "a released spot names the huddl, and opens the group while anyone can join it" do
    closed = %{"closed_huddl" => "Game Night", "group_name" => "Board Games"}
    message = Message.build(:spot_released, closed)

    assert message.title == "Your spot was released: Game Night"
    assert message.body == "Only members of Board Games can go now."
    assert message.opens == %{}

    public = Map.merge(closed, %{"group_id" => "g1", "group_slug" => "board-games"})
    assert Message.build(:spot_released, public).opens == %{group_id: "g1"}
  end

  test "a reminder is dropped once the huddl starts; other news waits for the phone" do
    assert Message.build({:huddl_reminder, 60}, @huddl).expires_at == ~U[2027-01-15 23:00:00Z]

    assert Message.build({:huddl_coming_up, 10_080}, @huddl).expires_at ==
             ~U[2027-01-15 23:00:00Z]

    assert Message.build(:huddl_cancelled, @huddl).expires_at == nil
  end
end
