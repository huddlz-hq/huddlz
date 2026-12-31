@async @database @conn
Feature: Organizer pages highlight the group's section
  As a group owner
  I want organizer pages to highlight my group under Organizing
  So that scheduling and editing never read as browsing or as my personal lists

  Background:
    Given the following users exist:
      | email                                  | display_name | role    |
      | owner+organizer-navigation@example.com | Owner User   | regular |
    And a public group "Navigation Portland Elixir" exists with owner "owner+organizer-navigation@example.com"
    And a huddl "Ash workshop" exists in "Navigation Portland Elixir" created by "owner+organizer-navigation@example.com"
    And I am signed in as "owner+organizer-navigation@example.com"

  Scenario: Scheduling a huddl highlights the group's huddlz
    When I visit the new huddl page for group "Navigation Portland Elixir"
    Then navigation should identify "Huddlz" under group "Navigation Portland Elixir" as the current destination

  Scenario: Editing a huddl highlights the group's huddlz
    When I visit the edit page for huddl "Ash workshop"
    Then navigation should identify "Huddlz" under group "Navigation Portland Elixir" as the current destination

  Scenario: Editing a group highlights its settings
    When I visit the edit page for group "Navigation Portland Elixir"
    Then navigation should identify "Group settings" under group "Navigation Portland Elixir" as the current destination

  Scenario: Managing locations highlights the group's settings
    When I visit the locations page for "Navigation Portland Elixir"
    Then navigation should identify "Group settings" under group "Navigation Portland Elixir" as the current destination
