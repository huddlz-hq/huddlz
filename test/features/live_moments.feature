@async @database @conn @live_moments
Feature: Open pages notice when a huddl starts and ends
  As someone who leaves a page open
  I want it to know what time it is
  So that a huddl under way looks like one, and one that is over is out of the way

  Background:
    Given the following users exist:
      | email                       | role | display_name |
      | owner-moments@example.com   | user | Owner Olive  |
      | invitee-moments@example.com | user | Invited Ida  |
    And a private group "On Time Hikers" exists with owner "owner-moments@example.com"
    And I am signed in as "owner-moments@example.com"

  Scenario: A huddl's page says when it has started
    Given "Sunrise hike" in "On Time Hikers" is about to start
    When I have the page of "Sunrise hike" open
    Then soon the page I have open says "Happening now"

  Scenario: My agenda says when a huddl has started
    Given "Sunrise hike" in "On Time Hikers" is about to start
    When I open the agenda
    Then soon the page I have open says "happening now"

  Scenario: My agenda counts down the hours to a huddl
    Given "Sunrise hike" in "On Time Hikers" is just over 3 hours away
    When I open the agenda
    Then soon the page I have open says "2 hours away"

  Scenario: A group's page lets go of a huddl that has ended
    Given "Sunrise hike" in "On Time Hikers" is about to end
    When I visit the group page for "On Time Hikers"
    Then soon the page I have open no longer lists "Sunrise hike"

  Scenario: A group's calendar says when a huddl has started
    Given "Sunrise hike" in "On Time Hikers" is about to start
    When I visit "/groups/on-time-hikers?tab=calendar"
    Then I should not see "Happening now"
    And soon the page I have open says "Happening now"

  Scenario: The organizer's overview asks for the turnout once a huddl has ended
    Given "Sunrise hike" in "On Time Hikers" is about to end
    When I visit "/organize/on-time-hikers"
    Then soon the page I have open says "has no turnout yet"

  Scenario: The organizer's list of upcoming huddlz lets go of one that has ended
    Given "Sunrise hike" in "On Time Hikers" is about to end
    When I visit "/organize/on-time-hikers/huddlz"
    Then soon the page I have open no longer lists "Sunrise hike"

  Scenario: An invitation expires while I read it
    Given the owner invites "invitee-moments@example.com" to "On Time Hikers"
    And the invitation of "invitee-moments@example.com" to "On Time Hikers" is about to expire
    And I am signed in as "invitee-moments@example.com"
    When I open my invitation to "On Time Hikers"
    Then soon the page I have open says "This invitation expired"

  Scenario: An invitation leaves my list when it expires
    Given the owner invites "invitee-moments@example.com" to "On Time Hikers"
    And the invitation of "invitee-moments@example.com" to "On Time Hikers" is about to expire
    And I am signed in as "invitee-moments@example.com"
    When I visit "/notifications?filter=invites"
    Then soon the page I have open says "No pending invitations"
