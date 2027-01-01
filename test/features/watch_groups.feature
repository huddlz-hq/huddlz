@async @database @conn
Feature: Watching a group before joining it
  As someone who isn't ready to join a group
  I want to keep an eye on how it's doing
  So that I can tell whether it's worth joining

  Background:
    Given the following users exist:
      | email                 | display_name |
      | owner.w@example.com   | Owner Olive  |
      | wren.w@example.com    | Wren Moss    |
    And a public group "Watched Tuesday Runners" exists with owner "owner.w@example.com"
    And I am signed in as "wren.w@example.com"

  Scenario: A watched group says how it's doing
    Given "Watched Tuesday Runners" has held a huddl with 2 RSVPs in each of the last 5 weeks
    And an upcoming huddl "Long Run" exists in "Watched Tuesday Runners"
    And 3 more people have RSVPd to "Long Run"
    When I visit the group page for "Watched Tuesday Runners"
    And I click the "Watch" button
    And I click "Watch" in the sidebar
    Then I should see "Neighborhood watch" as the page heading
    And the sidebar marks "Watch" as the current page
    And my watch on "Watched Tuesday Runners" says "Steady"
    And my watch on "Watched Tuesday Runners" says "5 huddlz in the last 12 weeks, with about 2 RSVPs each."
    And my watch on "Watched Tuesday Runners" says it meets next for "Long Run" with 4 going

  Scenario: A group that stopped meeting has gone quiet
    Given "Watched Tuesday Runners" started a year ago
    And "Watched Tuesday Runners" last held a huddl 8 weeks ago
    And I am watching "Watched Tuesday Runners"
    When I visit "/watch"
    Then my watch on "Watched Tuesday Runners" says "Gone quiet"
    And my watch on "Watched Tuesday Runners" says "Nothing public planned right now"

  Scenario: Stopping from the list
    Given I am watching "Watched Tuesday Runners"
    When I visit "/watch"
    And I click the "Stop watching" button
    Then I should see "You stopped watching Watched Tuesday Runners."
    And I should see "You're not watching any groups yet"

  Scenario: Stopping from the group page
    Given I am watching "Watched Tuesday Runners"
    When I visit the group page for "Watched Tuesday Runners"
    And I click the "Stop watching" button
    And I visit "/watch"
    Then I should see "You're not watching any groups yet"

  Scenario: Joining takes the group off the list until I leave it
    Given I am watching "Watched Tuesday Runners"
    When I visit "/watch"
    And I click the "Join group" button
    Then I should see "You joined Watched Tuesday Runners."
    And I should see "You're not watching any groups yet"
    And the join of "wren.w@example.com" to "Watched Tuesday Runners" is recorded as coming from "the Watch page"
    When "wren.w@example.com" leaves "Watched Tuesday Runners"
    And I visit "/watch"
    Then my watch on "Watched Tuesday Runners" says "Just starting out"

  Scenario: Members have no need to watch
    Given "wren.w@example.com" is a member of "Watched Tuesday Runners"
    When I visit the group page for "Watched Tuesday Runners"
    Then the "Watch" button should not be visible

  Scenario: Watching nobody yet
    When I visit "/watch"
    Then I should see "You're not watching any groups yet"
    When I click link "Browse groups"
    Then I should see "Browse groups" as the page heading
