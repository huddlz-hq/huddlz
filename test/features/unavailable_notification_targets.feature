@async @database @conn
Feature: Unavailable notification targets
  As a person reviewing past notifications
  I want unavailable destinations to be shown safely
  So that I keep the historical context without following a broken link

  Scenario: A deleted huddl remains visible without an Open action
    Given the following users exist:
      | email                                               | display_name | role |
      | member+unavailable-notification-targets@example.com | Test Member  | user |
    And I am signed in as "member+unavailable-notification-targets@example.com"
    And I have a notification for a deleted huddl named "Boat Drinks"
    When I visit "/notifications"
    Then I should see "Boat Drinks"
    And I should see "Destination unavailable"
    And I should not see "Open"
    And the "Mark read" button should be visible

  Scenario: News that a huddl was cancelled opens the huddl
    Given the following users exist:
      | email                      | display_name |
      | owner+targets@example.com  | Owner Olive  |
      | member+targets@example.com | Maya Chen    |
    And a public group "Target Book Club" exists with owner "owner+targets@example.com"
    And an upcoming huddl "Book swap" exists in "Target Book Club"
    And "member+targets@example.com" RSVPs to "Book swap"
    And the owner cancels "Book swap" because "Venue closed"
    And I am signed in as "member+targets@example.com"
    When I visit "/notifications"
    And I open the notification "Cancelled: Book swap"
    Then I should see "This huddl was cancelled"
    And I should see "Venue closed"
