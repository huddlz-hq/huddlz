@async @database @conn @admin_overview
Feature: Admin platform overview
  As an administrator
  I want one page with platform-wide figures
  So that I can tell whether huddlz is growing and being used

  Background:
    Given the following users exist:
      | email                 | role  | display_name |
      | admin553@example.com  | admin | Admin Alex   |
      | owner553@example.com  | user  | Owner Olive  |
      | member553@example.com | user  | Member Maya  |
    And a public group "Admin Overview Portland Elixir" exists with owner "owner553@example.com"
    And a public group "Founder Coffee" exists with owner "owner553@example.com"

  Scenario: Only administrators can open the overview
    Given I am signed in as "owner553@example.com"
    When I visit "/admin"
    Then I should see "You don't have access to the admin area."

  Scenario: The overview counts the whole platform
    Given "member553@example.com" is a member of "Admin Overview Portland Elixir"
    And the in-person huddl "Kickoff" in "Admin Overview Portland Elixir" ended 10 days ago with 4 RSVPs
    And the turnout for "Kickoff" was recorded as 3 in the room
    And the in-person huddl "Coffee" in "Founder Coffee" ended 5 days ago with 2 RSVPs
    And I am signed in as "admin553@example.com"
    When I visit "/admin"
    Then the platform "Active people" figure shows "1"
    And the platform "Groups that held a huddl" figure shows "2" and "2 groups now"
    And the platform "Huddlz held" figure shows "2"
    And the platform "RSVPs made" figure shows "6"
    And the platform "Show rate" figure shows "75%" and "From 1 counted huddl"
    And the platform "Counted" figure shows "1"
    And the platform "Skipped it" figure shows "0"
    And the platform "Didn't answer" figure shows "1"

  Scenario: Private group content is excluded without membership
    Given a private group "Quiet Club" exists with owner "owner553@example.com"
    And the in-person huddl "Members only" in "Quiet Club" ended 3 days ago with 2 RSVPs
    And I am signed in as "admin553@example.com"
    When I visit "/admin"
    Then the platform "Huddlz held" figure shows "0"
    And the platform "RSVPs made" figure shows "0"

  Scenario: Figures move with the period
    Given the in-person huddl "Old" in "Admin Overview Portland Elixir" ended 45 days ago with 5 RSVPs
    And I am signed in as "admin553@example.com"
    When I visit "/admin"
    Then the platform "Huddlz held" figure shows "1"
    When I click "30 days"
    Then the platform "Huddlz held" figure shows "0" and "1 in the 30 days before"

  Scenario: Groups are ranked by the activity they carried
    Given the in-person huddl "Kickoff" in "Admin Overview Portland Elixir" ended 10 days ago with 4 RSVPs
    And the turnout for "Kickoff" was recorded as 3 in the room
    And the in-person huddl "Coffee" in "Founder Coffee" ended 5 days ago with 2 RSVPs
    And I am signed in as "admin553@example.com"
    When I visit "/admin"
    Then the most active groups list "Admin Overview Portland Elixir" before "Founder Coffee"
    And the active group row for "Admin Overview Portland Elixir" shows "4 RSVPs" and "75%"
    And the active group row for "Founder Coffee" shows no show rate

  Scenario: Active groups count RSVPs for huddlz held in the selected period
    Given the in-person huddl "Recent" in "Admin Overview Portland Elixir" ended 10 days ago with 4 RSVPs
    And the RSVPs for "Recent" were made 100 days ago
    And 2 people are waitlisted for "Recent"
    And the in-person huddl "Earlier" in "Admin Overview Portland Elixir" ended 60 days ago with 2 RSVPs
    And the in-person huddl "Last season" in "Admin Overview Portland Elixir" ended 150 days ago with 3 RSVPs
    And the in-person huddl "Next week" in "Admin Overview Portland Elixir" is upcoming with 8 RSVPs
    And the in-person huddl "Future coffee" in "Founder Coffee" is upcoming with 20 RSVPs
    And I am signed in as "admin553@example.com"
    When I visit "/admin?period=30d"
    Then the active group row for "Admin Overview Portland Elixir" shows "4 RSVPs" and "1 huddl"
    And the most active groups do not list "Founder Coffee"
    When I click "90 days"
    Then the active group row for "Admin Overview Portland Elixir" shows "6 RSVPs" and "2 huddlz"
    When I click "12 months"
    Then the active group row for "Admin Overview Portland Elixir" shows "9 RSVPs" and "3 huddlz"

  Scenario: A quiet platform says so
    Given I am signed in as "admin553@example.com"
    When I visit "/admin"
    Then the platform "People" figure shows "3"
    And the platform "Joined" figure shows "3" and "was 0"
    And the platform "Deleted accounts" figure shows "0" and "was 0"
    And the platform "Show rate" figure shows "—" and "No turnout recorded yet"
    And I should see "No group held a huddl in this period."
    And I should see "Nothing scheduled in the next 30 days."

  Scenario: Coming up counts the next 30 days
    Given the in-person huddl "Next week" in "Admin Overview Portland Elixir" is upcoming with 3 RSVPs
    And I am signed in as "admin553@example.com"
    When I visit "/admin"
    Then the next 30 days show 1 huddl and 3 RSVPs
    And the next 30 days list "Next week"

  Scenario: Picking a day in the next 30 days shows what's on
    Given the huddl "Story swap" in "Founder Coffee" starts in 2 days with room for 8 and 3 RSVPs
    And the huddl "Chess night" in "Founder Coffee" starts in 9 days with room for 20 and 1 RSVPs
    And the huddl "Too far off" in "Founder Coffee" starts in 30 days with room for 20 and 1 RSVPs
    And I am signed in as "admin553@example.com"
    When I visit "/admin"
    Then the next 30 days show 2 huddlz and 4 RSVPs
    And the next 30 days list "Story swap"
    And the next 30 days list "3 of 8 going"
    And the next 30 days list "Chess night"
    When I pick the day 9 days from now
    Then the next 30 days list "Chess night"
    And the next 30 days do not list "Story swap"
    When I click "Back to up next"
    Then the next 30 days list "Story swap"

  Scenario: The next 30 days follow my clock, not the one where a huddl meets
    Given the huddl "Beach walk" in "Founder Coffee" starts in Pago Pago an hour from now
    And the huddl "Night market" in "Founder Coffee" starts in Kiritimati two hours from now
    And I am signed in as "admin553@example.com"
    When I open the admin overview from Kiritimati, where it is a day later than in Pago Pago
    Then the next 30 days show 2 huddlz and 0 RSVPs
    And the next 30 days list "Beach walk" before "Night market"

  @dashboard_overview
  Scenario: Platform figures are available through the dashboard only
    Given the in-person huddl "Kickoff" in "Admin Overview Portland Elixir" ended 10 days ago with 4 RSVPs
    When "admin553@example.com" reads the platform overview for "90d" through GraphQL
    Then the API refuses the platform overview
    When "owner553@example.com" reads the platform overview for "90d" through GraphQL
    Then the API refuses the platform overview

  Scenario: Someone who deletes their account is counted and leaves the total
    Given the account "member553@example.com" has been deleted
    And I am signed in as "admin553@example.com"
    When I visit "/admin"
    Then the platform "People" figure shows "2"
    And the platform "Joined" figure shows "3"
    And the platform "Deleted accounts" figure shows "1" and "was 0"
    And the last bar of the "Joined and deleted" chart reads "3 joined, 1 deleted"

  Scenario: Deleting an account that was never confirmed changes nothing
    Given "member553@example.com" has not confirmed their address
    And the account "member553@example.com" has been deleted
    And I am signed in as "admin553@example.com"
    When I visit "/admin"
    Then the platform "People" figure shows "2"
    And the platform "Joined" figure shows "2"
    And the platform "Deleted accounts" figure shows "0"
    And I should see "Only confirmed accounts count here"

  Scenario: The chart can show active people instead
    Given usage measurement began 200 days ago
    And "member553@example.com" used huddlz 1 day ago
    And I am signed in as "admin553@example.com"
    When I visit "/admin?period=30d"
    And I select "Active people" from "Chart"
    Then the last bar of the "Active people" chart reads "2"

  Scenario: Open reports are one step away
    Given "member553@example.com" is a member of "Founder Coffee"
    And "member553@example.com" has reported "owner553@example.com" for "spam"
    And I am signed in as "admin553@example.com"
    When I visit "/admin"
    And I click link "1 open report"
    Then I should see "Owner Olive"

  Scenario: User management lives under Users
    Given I am signed in as "admin553@example.com"
    When I visit "/admin/users"
    Then I should see "Owner Olive"
    And I can change the role of "member553@example.com"

  Scenario: Platform day buckets begin at midnight UTC
    When "admin553@example.com" views the platform overview for "30d"
    Then the platform chart buckets begin at midnight UTC
    When "admin553@example.com" views the platform overview for "90d"
    Then the platform chart buckets begin at midnight UTC

  Scenario: The annual total and chart cover the same twelve calendar months
    Given a huddl in "Admin Overview Portland Elixir" ended just before the twelve calendar months
    And a huddl in "Admin Overview Portland Elixir" ended in the first of the twelve calendar months
    When "admin553@example.com" views the platform overview for "12m"
    Then the annual platform total and chart both show 1 huddl held

  Scenario: Estimated account dates do not pretend to be measured sign-ups
    Given the sign-up date for "owner553@example.com" was estimated from confirmation
    And the sign-up date for "member553@example.com" was estimated from migration
    And I am signed in as "admin553@example.com"
    When I visit "/admin"
    Then the platform "People" figure shows "3"
    And the platform "Joined" figure shows "1"
    And the platform "Joined" figure is not compared with the period before
    And I should see "2 accounts signed up before we recorded dates, so they aren't counted as joined."
