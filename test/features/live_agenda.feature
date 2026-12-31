@async @database @conn @live_agenda
Feature: The agenda and calendar keep up while they are open
  As someone who leaves my agenda open
  I want it to follow my huddlz and my groups
  So that I never turn up for something that moved or was called off

  Background:
    Given the following users exist:
      | email                      | role | display_name |
      | owner-agenda@example.com   | user | Owner Olive  |
      | member-agenda@example.com  | user | Member Maya  |
      | visitor-agenda@example.com | user | Visitor Vic  |
    And a public group "Open Agenda Hikers" exists with owner "owner-agenda@example.com"
    And "member-agenda@example.com" is a member of "Open Agenda Hikers"

  Scenario: A huddl I RSVPd to follows its organizer
    Given the owner publishes "Sunrise hike" in "Open Agenda Hikers"
    And I am signed in as "member-agenda@example.com"
    When I open the agenda
    And "member-agenda@example.com" RSVPs to "Sunrise hike" in another session
    Then the page I have open says "Sunrise hike"
    When the owner renames "Sunrise hike" to "Sunset hike"
    Then the page I have open says "Sunset hike"
    When the owner cancels "Sunset hike"
    Then the page I have open says "Cancelled"

  Scenario: An RSVP made and given up somewhere else, in a group I have not joined
    Given the owner publishes "Sunrise hike" in "Open Agenda Hikers"
    And I am signed in as "visitor-agenda@example.com"
    When I open the agenda
    And "visitor-agenda@example.com" RSVPs to "Sunrise hike" in another session
    Then the page I have open says "Sunrise hike"
    When the owner renames the group "Open Agenda Hikers" to "Open Agenda Walkers"
    Then the page I have open says "Open Agenda Walkers"
    When "visitor-agenda@example.com" cancels the RSVP to "Sunrise hike"
    Then the page I have open no longer lists "Sunrise hike"

  Scenario: A spot opens up while I am on the waitlist
    Given the owner publishes "Sunrise hike" in "Open Agenda Hikers"
    And "Sunrise hike" has room for 1 people
    And "member-agenda@example.com" is on the waitlist for "Sunrise hike"
    And I am signed in as "member-agenda@example.com"
    When I open the agenda
    Then I should see "Waitlist"
    When "owner-agenda@example.com" cancels the RSVP to "Sunrise hike"
    Then the page I have open says "Going"

  Scenario: Everything my groups have on follows the groups
    Given I am signed in as "member-agenda@example.com"
    When I open the agenda
    And I switch to everything from my groups
    And the owner publishes "Sunrise hike" in "Open Agenda Hikers"
    Then the page I have open says "Sunrise hike"
    When the owner cancels "Sunrise hike"
    Then the page I have open no longer lists "Sunrise hike"

  Scenario: A group I join somewhere else brings its huddlz
    Given the owner publishes "Sunrise hike" in "Open Agenda Hikers"
    And I am signed in as "visitor-agenda@example.com"
    When I open the agenda
    And I switch to everything from my groups
    And "visitor-agenda@example.com" is a member of "Open Agenda Hikers"
    Then the page I have open says "Sunrise hike"
    When the owner renames "Sunrise hike" to "Sunset hike"
    Then the page I have open says "Sunset hike"

  Scenario: The groups I organize in the sidebar follow along
    Given I am signed in as "owner-agenda@example.com"
    When I open the agenda
    And the owner renames the group "Open Agenda Hikers" to "Open Agenda Walkers"
    Then the page I have open says "Open Agenda Walkers"
    When I open "Open Agenda Walkers" from the groups I organize
    Then I should see "Open Agenda Walkers"

  Scenario: The day I have open in the month stays open
    Given I am signed in as "member-agenda@example.com"
    And my RSVP "Book swap" is on day 16 of next month
    When I open next month in the month view
    And I open day 16
    And the owner renames "Book swap" to "Bigger book swap"
    Then the page I have open says "Bigger book swap"
    When "member-agenda@example.com" cancels the RSVP to "Bigger book swap"
    Then the page I have open says "Nothing on this day"
