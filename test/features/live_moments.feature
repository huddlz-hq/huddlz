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
    Then I should not see "Happening now"
    And soon the page I have open says "Happening now"

  Scenario: My agenda says when a huddl has started
    Given "Sunrise hike" in "On Time Hikers" is about to start
    When I open the agenda
    Then I should see "starting soon"
    And soon the page I have open says "Happening now"

  Scenario: My agenda counts down the hours to a huddl
    Given "Sunrise hike" in "On Time Hikers" is just over 3 hours away
    When I open the agenda
    Then I should see "3 hours away"
    And soon the page I have open says "2 hours away"

  Scenario: A group's page lets go of a huddl that has ended
    Given "Sunrise hike" in "On Time Hikers" is about to end
    When I visit the group page for "On Time Hikers"
    Then I should see "Sunrise hike"
    And soon the page I have open no longer lists "Sunrise hike"

  Scenario: A group's calendar says when a huddl has started
    Given "Sunrise hike" in "On Time Hikers" is about to start
    When I visit "/groups/on-time-hikers?tab=calendar"
    Then I should not see "Happening now"
    And soon the page I have open says "Happening now"

  Scenario: The organizer's overview asks for the turnout once a huddl has ended
    Given "Sunrise hike" in "On Time Hikers" is about to end
    When I visit "/organize/on-time-hikers"
    Then I should not see "has no turnout yet"
    And soon the page I have open says "has no turnout yet"

  Scenario: The turnout I am writing down stays when another huddl ends
    Given the in-person huddl "Autumn hike" in "On Time Hikers" ended yesterday with 4 RSVPs
    And "Sunrise hike" in "On Time Hikers" is about to end
    And I visit "/organize/on-time-hikers"
    When I click "Add turnout"
    And I fill in "People in the room" with "3"
    Then I should see "Sunrise hike"
    And soon the page I have open no longer lists "Sunrise hike"
    And the "People in the room" field still reads "3"
    When I click the "Cancel" button
    Then the page I have open says "Sunrise hike"

  Scenario: The organizer's list of upcoming huddlz lets go of one that has ended
    Given "Sunrise hike" in "On Time Hikers" is about to end
    When I visit "/organize/on-time-hikers/huddlz"
    Then I should see "Sunrise hike"
    And soon the page I have open no longer lists "Sunrise hike"

  Scenario: The organizer's list of past huddlz takes in one that has just ended
    Given "Sunrise hike" in "On Time Hikers" is about to end
    When I visit "/organize/on-time-hikers/huddlz?filter=past"
    Then I should not see "Sunrise hike"
    And soon the page I have open says "Sunrise hike"

  Scenario: An invitation expires while I read it
    Given the owner invites "invitee-moments@example.com" to "On Time Hikers"
    And I am signed in as "invitee-moments@example.com"
    And the invitation of "invitee-moments@example.com" to "On Time Hikers" is about to expire
    When I open my invitation to "On Time Hikers"
    Then I should not see "This invitation expired"
    And soon the page I have open says "This invitation expired"

  Scenario: An invitation leaves my list when it expires
    Given the owner invites "invitee-moments@example.com" to "On Time Hikers"
    And I am signed in as "invitee-moments@example.com"
    And the invitation of "invitee-moments@example.com" to "On Time Hikers" is about to expire
    When I visit "/notifications?filter=invites"
    Then I should see "On Time Hikers"
    And soon the page I have open says "No pending invitations"
