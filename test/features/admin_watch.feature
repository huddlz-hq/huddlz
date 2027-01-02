@database @conn
Feature: The admin overview shows how much the Neighborhood watch is used
  As the person running huddlz
  I want to see how many people use the Neighborhood watch and what comes of it
  So that I know whether it earns its place

  Background:
    Given the following users exist:
      | email               | role  | display_name |
      | admin.w@example.com | admin | Admin Alex   |
      | owner.w@example.com | user  | Owner Olive  |
      | wren.w@example.com  | user  | Wren Moss    |
      | sol.w@example.com   | user  | Sol Reyes    |
      | kit.w@example.com   | user  | Kit Banks    |
    And a public group "Watched Tuesday Runners" exists with owner "owner.w@example.com"

  Scenario: Counting the people who open it
    Given I am signed in as "wren.w@example.com"
    And I visit "/watch"
    And I visit "/watch"
    And I am signed in as "admin.w@example.com"
    When I visit "/admin"
    Then the Watch panel shows 1 for "People who opened it"

  Scenario: What became of the people watching
    Given "wren.w@example.com" is watching "Watched Tuesday Runners"
    And "sol.w@example.com" is watching "Watched Tuesday Runners"
    And "kit.w@example.com" is watching "Watched Tuesday Runners"
    And "wren.w@example.com" joins "Watched Tuesday Runners" after watching it
    And "sol.w@example.com" RSVPs to a huddl of "Watched Tuesday Runners" after watching it
    And I am signed in as "admin.w@example.com"
    When I visit "/admin"
    Then the Watch panel shows 2 for "People watching now"
    And the Watch panel says "people are watching 1 group now"
    And the Watch panel says "3 new watches"
    And the Watch panel shows 1 for "Joined the group"
    And the Watch panel shows 1 for "RSVPd without joining"
    And the Watch panel shows 1 for "Still watching"

  Scenario: A group that is no longer public is not counted
    Given a public group "Watched Book Club" exists with owner "admin.w@example.com"
    And "wren.w@example.com" is watching "Watched Book Club"
    And the owner makes "Watched Book Club" private
    And I am signed in as "admin.w@example.com"
    When I visit "/admin"
    Then the Watch panel shows 0 for "People watching now"

  Scenario: The panel follows the period and compares it with the one before
    Given "wren.w@example.com" opened the Neighborhood watch 70 days ago
    And "wren.w@example.com" opened the Neighborhood watch 45 days ago
    And "sol.w@example.com" opened the Neighborhood watch 45 days ago
    And "sol.w@example.com" opened the Neighborhood watch 5 days ago
    And I am signed in as "admin.w@example.com"
    When I visit "/admin?period=30d"
    Then the Watch panel shows 1 for "People who opened it"
    And the Watch panel says "2 people opened it in the 30 days before"

  Scenario: A period that starts before anyone used it says so
    Given "wren.w@example.com" opened the Neighborhood watch 10 days ago
    And I am signed in as "admin.w@example.com"
    When I visit "/admin?period=90d"
    Then the Watch panel says "Measured since"
    And the Watch panel does not say "days before"

  Scenario: Nobody has used it yet
    Given I am signed in as "admin.w@example.com"
    When I visit "/admin"
    Then the Watch panel shows 0 for "People who opened it"
    And the Watch panel says "Nobody started watching a group in this period"
    And the Watch panel does not say "days before"
