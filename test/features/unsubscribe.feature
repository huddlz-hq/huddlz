@async @database @conn
Feature: Unsubscribe URL
  As a user
  I want a safe way to opt out of an email category from the email itself
  So that I do not have to sign in just to silence a single trigger

  Scenario: A signed-in user confirms a valid unsubscribe URL and the preference flips
    Given I am signed in as "unsub@example.com" with password "Password123!"
    When I visit the unsubscribe URL for trigger "rsvp_received"
    Then I should see "Stop this email?"
    And the user "unsub@example.com" should not have trigger "rsvp_received" disabled
    When I confirm the unsubscribe
    Then I should see "You won't get"
    And I should see "Choose which emails huddlz sends you"
    And the user "unsub@example.com" should have trigger "rsvp_received" disabled

  Scenario: Someone who isn't signed in hears that the email has stopped
    Given I am signed in as "unsub@example.com" with password "Password123!"
    When I visit the unsubscribe URL for trigger "rsvp_received" on a device where I'm signed out
    And I confirm the unsubscribe
    Then I should see "The address this link was sent to won't get"
    And I should see "Someone RSVPd to a huddl I organize"
    And I should see "Sign in to choose your emails"
    And the user "unsub@example.com" should have trigger "rsvp_received" disabled

  Scenario: Someone signed in to another account hears whose email has stopped
    Given I am signed in as "unsub@example.com" with password "Password123!"
    When I visit the unsubscribe URL for trigger "rsvp_received" on a device where someone else is signed in
    Then I should not see "You can turn them back on"
    And I confirm the unsubscribe
    Then I should see "The address this link was sent to won't get"
    And I should not see "Sign in to choose your emails"
    And the user "unsub@example.com" should have trigger "rsvp_received" disabled

  Scenario: An invalid unsubscribe token redirects with an error
    When I visit "/unsubscribe/not-a-token"
    Then I should see "This unsubscribe link is invalid or has expired."
