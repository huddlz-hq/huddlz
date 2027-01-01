@async @database @conn
Feature: Waitlist
  As a user trying to attend a full huddl
  I want to join a waitlist
  So that I can attend if a spot opens up

  Background:
    Given the following users exist:
      | email                          | display_name | role     |
      | organizer+waitlist@example.com | Organizer    | verified |
      | member+waitlist@example.com    | Member       | verified |
      | hopeful@example.com            | Hopeful      | verified |
    And the following group exists:
      | name                 | description      | is_public | owner_email                    |
      | Waitlist Tech Meetup | Local tech group | true      | organizer+waitlist@example.com |
    And "member+waitlist@example.com" is a member of "Waitlist Tech Meetup"
    And "hopeful@example.com" is a member of "Waitlist Tech Meetup"
    And the following capped huddl exists in "Waitlist Tech Meetup":
      | title              | description   | event_type | starts_at    | virtual_link                | max_attendees |
      | Capped Code Review | Limited seats | virtual    | tomorrow 2pm | https://zoom.us/j/123456789 | 2             |
    And "member+waitlist@example.com" has RSVPed to "Capped Code Review"

  Scenario: User joins the waitlist when the huddl is full
    Given I am logged in as "hopeful@example.com"
    When I visit the "Capped Code Review" huddl page
    Then I should see "This huddl is full"
    And I should see "Join waitlist"

    When I click "Join waitlist"
    Then I should see "Added to the waitlist"
    And I should see "On waitlist"
    And I should see "Leave waitlist"

  Scenario: User leaves the waitlist
    Given I am logged in as "hopeful@example.com"
    And I have joined the waitlist for "Capped Code Review"
    When I visit the "Capped Code Review" huddl page
    Then I should see "On waitlist"

    When I click "Leave waitlist"
    Then I should see "You'll lose your place in line"
    When I click "Yes, leave the waitlist"
    Then I should see "Removed from the waitlist"
    And I should see "Join waitlist"
    And I should not see "On waitlist"

  Scenario: A spot opens while someone is asked about leaving the waitlist
    Given I am logged in as "hopeful@example.com"
    And I have joined the waitlist for "Capped Code Review"
    When I visit the "Capped Code Review" huddl page
    And I click "Leave waitlist"
    Then I should see "Leave the waitlist?"
    When "member+waitlist@example.com" cancels their RSVP to "Capped Code Review"
    Then I should see "A spot just opened up, so you're going"
    And I should see "You're attending"
    And I should not see "Leave the waitlist?"
    And I should not see "Give up your spot?"

  Scenario: User is warned before giving up a spot in a full huddl
    Given I am logged in as "member+waitlist@example.com"
    When I visit the "Capped Code Review" huddl page
    And I click "Cancel RSVP"
    Then I should see "This huddl is full, so you may not get your spot back"
    When I click "Keep my spot"
    Then I should see "You're attending"

    When I click "Cancel RSVP"
    And I click "Yes, give up my spot"
    Then I should see "RSVP cancelled."
    And I should not see "You're attending"

  Scenario: The huddl is cancelled while someone is asked about leaving the waitlist
    Given I am logged in as "hopeful@example.com"
    And I have joined the waitlist for "Capped Code Review"
    When I visit the "Capped Code Review" huddl page
    And I click "Leave waitlist"
    Then I should see "Leave the waitlist?"
    When the owner cancels "Capped Code Review"
    Then I should see "This huddl was cancelled"
    And I should not see "Leave the waitlist?"

  Scenario: The huddl is cancelled while someone is asked about giving up their spot
    Given I am logged in as "member+waitlist@example.com"
    When I visit the "Capped Code Review" huddl page
    And I click "Cancel RSVP"
    Then I should see "Give up your spot?"
    When the owner cancels "Capped Code Review"
    Then I should see "This huddl was cancelled"
    And I should not see "Give up your spot?"

  Scenario: User is promoted when an attendee cancels
    Given I am logged in as "hopeful@example.com"
    And I have joined the waitlist for "Capped Code Review"
    When "member+waitlist@example.com" cancels their RSVP to "Capped Code Review"
    And "member+waitlist@example.com" cancels their RSVP to "Capped Code Review"
    And I visit the "Capped Code Review" huddl page
    Then I should see "You're attending"
    And I should not see "On waitlist"
    And "hopeful@example.com" has one notification about getting a spot at "Capped Code Review"
