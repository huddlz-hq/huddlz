@async @database @conn @live_group_pages
Feature: Group pages keep up while they are open
  As someone with a group's page open
  I want it to follow what happens in the group
  So that I never act on something that is no longer true

  Background:
    Given the following users exist:
      | email                   | role | display_name |
      | owner-live@example.com   | user | Owner Olive  |
      | member-live@example.com  | user | Member Maya  |
    And a public group "Live Page Hikers" exists with owner "owner-live@example.com"
    And "member-live@example.com" is a member of "Live Page Hikers"

  Scenario: The group's huddlz follow what its organizers and members do
    Given I am signed in as "member-live@example.com"
    And I visit the group page for "Live Page Hikers"
    When the owner publishes "Sunrise hike" in "Live Page Hikers"
    Then the page I have open says "Sunrise hike"
    When "member-live@example.com" RSVPs to "Sunrise hike" in another session
    Then the page I have open says "2 RSVPs"
    When the owner renames "Sunrise hike" to "Sunset hike"
    Then the page I have open says "Sunset hike"
    When the owner cancels "Sunset hike"
    Then the page I have open no longer lists "Sunset hike"

  Scenario: The later dates of a series appear once they are ready
    Given I visit the group page for "Live Page Hikers"
    When the owner publishes "Monday stroll" in "Live Page Hikers" for 3 weeks
    Then the page I have open lists 1 "Monday stroll"
    When the later dates of the series are ready
    Then the page I have open lists 3 "Monday stroll"

  Scenario: A huddl that has started stays on the group's page until it ends
    Given "Lunch walk" is happening now in "Live Page Hikers"
    When I visit the group page for "Live Page Hikers"
    Then I should see "Lunch walk"

  Scenario: A visitor stops seeing a group that turns private
    Given I visit the group page for "Live Page Hikers"
    When the owner makes "Live Page Hikers" private
    Then the page I have open says "Group not found"

  Scenario: A renamed group carries on at its new address
    Given I am signed in as "member-live@example.com"
    And I visit the group page for "Live Page Hikers"
    When the owner renames the group "Live Page Hikers" to "Live Page Walkers"
    Then the page I have open says "Live Page Walkers"
    And the page I have open is at "/groups/live-page-walkers"

  Scenario: Members see that a group was archived
    Given I am signed in as "member-live@example.com"
    And I visit the group page for "Live Page Hikers"
    When the owner archives the group "Live Page Hikers"
    Then the page I have open says "This group is archived"

  Scenario: A huddl's page follows its group
    Given the owner publishes "Sunrise hike" in "Live Page Hikers"
    And I have the page of "Sunrise hike" open
    When the owner renames the group "Live Page Hikers" to "Live Page Walkers"
    Then the page I have open says "Live Page Walkers"
    When the owner makes "Live Page Walkers" private
    Then the page I have open is gone

  Scenario: A huddl's page shows turnout written down somewhere else
    Given the in-person huddl "Autumn hike" in "Live Page Hikers" ended yesterday with 4 RSVPs
    And I am signed in as "owner-live@example.com"
    And I visit the huddl "Autumn hike"
    Then I should see "Turnout not recorded"
    When the turnout for "Autumn hike" was recorded as 2 in the room
    Then the page I have open says "50% showed"

  Scenario: Editing a huddl still works after its group was renamed
    Given the owner publishes "Sunrise hike" in "Live Page Hikers"
    And I am signed in as "owner-live@example.com"
    And I have the page of "Sunrise hike" open
    When the owner renames the group "Live Page Hikers" to "Live Page Walkers"
    Then the page I have open says "Live Page Walkers"
    When I click "Edit huddl"
    Then I should see "Save"

  Scenario: A draft deleted somewhere else is gone
    Given the draft huddl "Rough idea" exists in group "Live Page Hikers"
    And I am signed in as "owner-live@example.com"
    And I have the page of "Rough idea" open
    When the owner deletes "Rough idea"
    Then the page I have open is gone

  Scenario: An organizer's list of huddlz drops a draft deleted somewhere else
    Given the draft huddl "Rough idea" exists in group "Live Page Hikers"
    And I am signed in as "owner-live@example.com"
    And I visit "/organize/live-page-hikers/huddlz?filter=draft"
    Then I should see "Rough idea"
    When the owner deletes "Rough idea"
    Then the page I have open no longer lists "Rough idea"

  Scenario: The turnout I am writing down stays while the list follows the group
    Given the in-person huddl "Autumn hike" in "Live Page Hikers" ended yesterday with 4 RSVPs
    And the in-person huddl "Winter hike" in "Live Page Hikers" ended 3 days ago with 4 RSVPs
    And the turnout for "Winter hike" was recorded as 1 in the room
    And I am signed in as "owner-live@example.com"
    And I visit "/organize/live-page-hikers/huddlz?filter=past"
    When I click "Add turnout"
    And I fill in "People in the room" with "3"
    And the turnout for "Winter hike" was recorded as 2 in the room
    Then the page I have open says "50% showed"
    And the "People in the room" field still reads "3"

  Scenario: An organizer's overview follows the group
    Given I am signed in as "owner-live@example.com"
    And I visit "/organize/live-page-hikers"
    When the owner publishes "Sunrise hike" in "Live Page Hikers"
    Then the page I have open says "Sunrise hike"
    When the owner renames the group "Live Page Hikers" to "Live Page Walkers"
    Then the page I have open says "Live Page Walkers"
    And the page I have open is at "/organize/live-page-walkers"

  Scenario: A group's settings keep what I am typing while things happen in the group
    Given I am signed in as "owner-live@example.com"
    And I visit "/organize/live-page-hikers/settings"
    And I fill in "Description" with "We meet on Tuesdays"
    When the owner publishes "Sunrise hike" in "Live Page Hikers"
    And someone joins "Live Page Hikers"
    Then "Description" still says "We meet on Tuesdays"

  Scenario: A renamed group's settings can still be saved
    Given I am signed in as "owner-live@example.com"
    And I visit "/organize/live-page-hikers/settings"
    When the owner renames the group "Live Page Hikers" to "Live Page Walkers"
    Then the page I have open is at "/organize/live-page-walkers/settings"
    When I fill in "Description" with "We meet on Tuesdays"
    And I click "Save changes"
    Then the page I have open is at "/groups/live-page-walkers"
    And I should see "We meet on Tuesdays"

  Scenario: An organizer's overview stays readable when the group is archived
    Given I am signed in as "owner-live@example.com"
    And I visit "/organize/live-page-hikers"
    When the owner archives the group "Live Page Hikers"
    Then the page I have open says "This group is archived"
    And I should see "Recent activity"

  Scenario: What I am about to do to a member waits while the group is renamed
    Given I am signed in as "owner-live@example.com"
    And I open the organizer roster for "Live Page Hikers"
    When I choose "Remove from group" from the menu for "Member Maya"
    And the owner renames the group "Live Page Hikers" to "Live Page Walkers"
    Then the page I have open says "Live Page Walkers"
    And the page I have open is at "/organize/live-page-walkers/members"
    And I should see "Remove Member Maya?"

  Scenario: Other pages I open from a renamed group's page still work
    Given I am signed in as "owner-live@example.com"
    And I visit the group page for "Live Page Hikers"
    When the owner renames the group "Live Page Hikers" to "Live Page Walkers"
    Then the page I have open says "Live Page Walkers"
    And the page I have open is at "/groups/live-page-walkers"
    When I open "Live Page Walkers" from the groups I organize
    Then I should see "Recent activity"

  Scenario: The list of groups I organize follows a renamed group
    Given I am signed in as "owner-live@example.com"
    And I visit "/organize"
    When the owner renames the group "Live Page Hikers" to "Live Page Walkers"
    Then the page I have open says "Live Page Walkers"
    When I open "Live Page Walkers" from the groups I organize
    Then I should see "Recent activity"

  Scenario: The list of groups I organize counts a new member
    Given I am signed in as "owner-live@example.com"
    And I visit "/organize"
    Then I should see "2 members"
    When someone joins "Live Page Hikers"
    Then the page I have open says "3 members"
