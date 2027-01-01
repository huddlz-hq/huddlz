@async @database @conn
Feature: Notification preferences
  As a user
  I want to control which emails huddlz sends me
  So that my inbox reflects what I actually care about

  Scenario: Turning an email off saves right away
    Given I am signed in as "settings@example.com" with password "Password123!"
    When I visit "/profile/notifications"
    And I turn off "Confirmation when I RSVP to a huddl"
    Then the page confirms the change was saved
    And there is no Save button
    When I visit "/profile/notifications"
    Then "Confirmation when I RSVP to a huddl" is off

  Scenario: A settings page left open does not undo an unsubscribe from an email
    Given I am signed in as "two-tabs@example.com" with password "Password123!"
    When I visit "/profile/notifications"
    And I unsubscribe from "rsvp_received" through an email, elsewhere
    And I turn off "Confirmation when I RSVP to a huddl"
    Then "Someone RSVPd to a huddl I organize" is off
    When I visit "/profile/notifications"
    Then "Someone RSVPd to a huddl I organize" is off
    And "Confirmation when I RSVP to a huddl" is off

  Scenario: Digests stay hidden until they exist
    Given I am signed in as "digest@example.com" with password "Password123!"
    When I visit "/profile/notifications"
    Then I should not see "Digests"
    And "Weekly digest of upcoming huddlz" has no switch

  Scenario: Essentials are listed without switches
    Given I am signed in as "essentials@example.com" with password "Password123!"
    When I visit "/profile/notifications"
    Then the always-sent list names "Password changed"
    And "Password changed" has no switch

  Scenario: User can reach notification preferences from the sidebar
    Given I am signed in as "linknav@example.com" with password "Password123!"
    When I go to my profile page
    And I click "Email settings" in the sidebar
    Then I should see "Choose which emails huddlz sends you"
    And the sidebar marks "Email settings" as the current page
