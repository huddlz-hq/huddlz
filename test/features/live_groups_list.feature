@async @database @conn @live_groups_list
Feature: My list of groups keeps up while it is open
  As someone in a few groups
  I want my list of groups to follow them
  So that what I see is what I would find on opening one

  Background:
    Given the following users exist:
      | email                      | role | display_name |
      | owner-list@example.com     | user | Owner Olive  |
      | member-list@example.com    | user | Member Maya  |
      | visitor-list@example.com   | user | Visitor Vic  |
    And a public group "Open List Hikers" exists with owner "owner-list@example.com"
    And "member-list@example.com" is a member of "Open List Hikers"

  Scenario: My groups follow their organizers and members
    Given I am signed in as "member-list@example.com"
    When I visit "/groups"
    Then I should see "2 members"
    When someone joins "Open List Hikers"
    Then the page I have open says "3 members"
    When the owner renames the group "Open List Hikers" to "Open List Walkers"
    Then the page I have open says "Open List Walkers"
    When the owner archives the group "Open List Walkers"
    Then the page I have open no longer lists "Open List Walkers"

  Scenario: A group I join somewhere else follows along too
    Given I am signed in as "visitor-list@example.com"
    When I visit "/groups"
    And "visitor-list@example.com" is a member of "Open List Hikers"
    Then the page I have open says "Open List Hikers"
    When the owner renames the group "Open List Hikers" to "Open List Walkers"
    Then the page I have open says "Open List Walkers"

  Scenario: A group I start somewhere else appears
    Given I am signed in as "visitor-list@example.com"
    When I visit "/groups"
    And "visitor-list@example.com" starts the group "Open List Readers" in another session
    Then the page I have open says "Open List Readers"
    And the page I have open no longer lists "No groups yet"

  Scenario: A group archived somewhere else joins my archived groups
    Given I am signed in as "owner-list@example.com"
    When I visit "/groups?filter=archived"
    Then I should see "No archived groups"
    When the owner archives the group "Open List Hikers"
    Then the page I have open no longer lists "No archived groups"

  Scenario: The groups I organize in the sidebar follow along
    Given I am signed in as "owner-list@example.com"
    When I visit "/groups"
    And the owner renames the group "Open List Hikers" to "Open List Walkers"
    Then the page I have open says "Open List Walkers"
    When I open "Open List Walkers" from the groups I organize
    Then I should see "Open List Walkers"

  Scenario: Groups I drop in on follow my RSVPs
    Given the owner publishes "Sunrise hike" in "Open List Hikers"
    And I am signed in as "visitor-list@example.com"
    When I visit "/groups"
    And "visitor-list@example.com" RSVPs to "Sunrise hike" in another session
    Then the page I have open says "You're going to Sunrise hike"
    When the owner renames "Sunrise hike" to "Sunset hike"
    Then the page I have open says "You're going to Sunset hike"
    When "visitor-list@example.com" cancels the RSVP to "Sunset hike"
    Then the page I have open no longer lists "Sunset hike"
