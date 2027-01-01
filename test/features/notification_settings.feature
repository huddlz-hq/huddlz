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
    And I should see "A group I belong to was archived or deleted"
    But I should not see "Email address changed"

  Scenario: User can reach notification preferences from the sidebar
    Given I am signed in as "linknav@example.com" with password "Password123!"
    When I go to my profile page
    And I click "Email settings" in the sidebar
    Then I should see "Choose which emails huddlz sends you"
    And the sidebar marks "Email settings" as the current page

  Scenario: Choosing when to be reminded
    Given I am signed in as "times@example.com" with password "Password123!"
    When I visit "/profile/notifications"
    Then "Reminders" lists "1 day before, 1 hour before"
    When I add "1 week" to "Reminders"
    And I add 45 "minutes" to "Reminders"
    And I remove "1 hour before" from "Reminders"
    Then "Reminders" lists "1 week before, 1 day before, 45 minutes before"
    When I visit "/profile/notifications"
    Then "Reminders" lists "1 week before, 1 day before, 45 minutes before"

  Scenario: Choosing when to hear about new huddlz again
    Given I am signed in as "before@example.com" with password "Password123!"
    When I visit "/profile/notifications"
    Then "New huddlz in your groups" lists "When it's announced, 1 week before"
    When I remove "1 week before" from "New huddlz in your groups"
    Then "New huddlz in your groups" lists "When it's announced"
    And "Reminders" lists "1 day before, 1 hour before"

  Scenario: A time added on another device stays
    Given I am signed in as "devices@example.com" with password "Password123!"
    When I visit "/profile/notifications"
    And I add "2 days" to "Reminders" on another device, with its email off
    And I remove "1 hour before" from "Reminders"
    Then "Reminders" lists "2 days before, 1 day before"
    And the email "2 days before" a huddl I'm going to is off

  Scenario: A time that is too close is refused
    Given I am signed in as "close@example.com" with password "Password123!"
    When I visit "/profile/notifications"
    And I add 5 "minutes" to "Reminders"
    Then I should see "Choose a time between 10 minutes and 4 weeks before"
    And "Reminders" lists "1 day before, 1 hour before"

  Scenario: Five times are the most
    Given I am signed in as "many@example.com" with password "Password123!"
    When I visit "/profile/notifications"
    And I add "2 weeks" to "Reminders"
    And I add "1 week" to "Reminders"
    And I add "2 days" to "Reminders"
    Then I can't add another time to "Reminders"

  Scenario: Turning off the email for one reminder
    Given I am signed in as "one@example.com" with password "Password123!"
    When I visit "/profile/notifications"
    Then the email "1 day before" a huddl I'm going to is on
    And nothing on the page mentions a phone
    When I turn off the email "1 day before" a huddl I'm going to
    And I visit "/profile/notifications"
    Then the email "1 day before" a huddl I'm going to is off
    And the email "1 hour before" a huddl I'm going to is on
