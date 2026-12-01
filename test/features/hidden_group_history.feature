@async @database @conn @hidden_group_history
Feature: A cancelled huddl in a former member's schedule
  Background:
    Given the following users exist:
      | email              | display_name |
      | owner@example.com  | Owner        |
      | former@example.com | Former       |
    And I am signed in as "former@example.com"
    And a private group "Saturday Readers" exists with owner "owner@example.com"
    And an upcoming huddl "Book swap" exists in "Saturday Readers"
    And "former@example.com" is a member of "Saturday Readers"
    And "former@example.com" RSVPs to "Book swap"
    And the owner cancels "Book swap" because "Venue closed"
    And the owner removes "former@example.com" from "Saturday Readers"

  Scenario: The agenda keeps the cancellation after I leave the group
    When I open the agenda
    Then I should see "Book swap"
    And I should see "Cancelled"
    And I should not see "Saturday Readers"
