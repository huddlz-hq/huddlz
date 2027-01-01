defmodule Huddlz.Notifications.SummaryTest do
  use ExUnit.Case, async: true

  alias Huddlz.Notifications.Summary
  alias Huddlz.Notifications.Triggers

  describe "summarize/2" do
    test "every registered trigger returns a non-nil title" do
      for trigger <- Map.keys(Triggers.all()) do
        result = Summary.summarize(trigger, %{})
        assert is_binary(result.title), "trigger #{trigger} produced a nil/non-binary title"
        assert result.title != "", "trigger #{trigger} produced an empty title"
      end
    end

    test "RSVP confirmation uses tense-agnostic phrasing" do
      result = Summary.summarize(:rsvp_confirmation, %{"huddl_title" => "Boat Drinks"})
      assert result.title == "RSVP confirmed: Boat Drinks"
    end

    test "Reminder titles avoid time-relative wording" do
      r24 = Summary.summarize({:huddl_reminder, 1440}, %{"huddl_title" => "Boat Drinks"})
      r1 = Summary.summarize({:huddl_reminder, 60}, %{"huddl_title" => "Boat Drinks"})

      assert r24.title == "Reminder: Boat Drinks (1 day before)"
      assert r1.title == "Reminder: Boat Drinks (1 hour before)"
    end

    test "description uses absolute date when starts_at_iso is present" do
      result =
        Summary.summarize(:huddl_new, %{
          "huddl_title" => "Friday Coffee",
          "group_name" => "Founder Coffee",
          "starts_at_iso" => "2026-05-10T09:00:00Z"
        })

      assert result.description == "Starts May 10, 2026"
    end

    test "huddl update copy identifies a time change and includes the new time" do
      result =
        Summary.summarize(:huddl_updated, %{
          "changed_fields" => ["starts_at"],
          "starts_at_iso" => "2026-05-10T09:30:00Z"
        })

      assert result.description ==
               "Changed: the start time. Scheduled for Sun May 10, 2026 at 9:30 AM UTC."
    end

    test "huddl update copy identifies non-time changes without implying a schedule change" do
      result =
        Summary.summarize(:huddl_updated, %{
          "changed_fields" => ["max_attendees", "is_private"],
          "starts_at_iso" => "2026-05-10T09:30:00Z"
        })

      assert result.description == "Changed: the capacity, the privacy."
    end

    test "series update copy identifies the change and the next retained huddl" do
      result =
        Summary.summarize(:huddl_series_updated, %{
          "changed_fields" => ["schedule"],
          "starts_at_iso" => "2026-05-10T09:30:00Z"
        })

      assert result.description ==
               "Changed: the recurring schedule. Next huddl: Sun May 10, 2026 at 9:30 AM UTC."
    end

    test "description is nil when no date is present" do
      result = Summary.summarize(:rsvp_confirmation, %{"huddl_title" => "Boat Drinks"})
      assert is_nil(result.description)
    end

    test "source_url builds a huddl path when group_slug + huddl_id are present" do
      result =
        Summary.summarize(:rsvp_confirmation, %{
          "huddl_id" => "abc",
          "group_slug" => "phoenix-elixir-meetup"
        })

      assert result.source_url == "/groups/phoenix-elixir-meetup/huddlz/abc"
    end

    test "source_url honors an accessible fallback target" do
      result =
        Summary.summarize(:huddl_updated, %{
          "target_path" => "/notifications",
          "huddl_id" => "abc",
          "group_slug" => "phoenix-elixir-meetup"
        })

      assert result.source_url == "/notifications"
    end

    test "a deleted group isn't called archived" do
      archived = %{"group_name" => "Quiet Club", "archived_at" => "2026-12-31T00:00:00Z"}
      assert Summary.summarize(:group_archived, archived).title == "Archived: Quiet Club"

      assert Summary.summarize(:group_archived, %{"group_name" => "Quiet Club"}).title ==
               "Deleted: Quiet Club"
    end

    test "new stickers are named, three at most" do
      one = Summary.summarize(:sticker_earned, %{"stickers" => ["Octopus"]})
      assert one.title == "New sticker: Octopus"
      assert one.description == nil
      assert one.source_url == "/stickers"

      five = Summary.summarize(:sticker_earned, %{"stickers" => ~w(A B C D E)})
      assert five.title == "5 new stickers"
      assert five.description == "A, B, C and 2 more"
    end

    test "source_url falls back to a group page when only group_slug is present" do
      result = Summary.summarize(:group_member_joined, %{"group_slug" => "founder-coffee"})
      assert result.source_url == "/groups/founder-coffee"
    end

    test "source_url is /profile for account-level triggers" do
      assert Summary.summarize(:password_changed, %{}).source_url == "/profile"
      assert Summary.summarize(:account_role_changed, %{}).source_url == "/profile"
    end

    test "source_url is nil when no payload keys match" do
      assert Summary.summarize(:huddl_new, %{}).source_url == nil
    end
  end
end
