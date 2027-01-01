@async @database @conn
Feature: Hearing about new huddlz in a group
  As a member of a group
  I want one message when huddlz are added, and another before the ones I haven't answered
  So that I hear about them in time without being flooded

  Background:
    Given "Board Gamers" has a member, and an organizer besides its owner

  Scenario: A new series is announced once and says that it repeats
    When the owner schedules a weekly series
    Then the member gets one email, about a new huddl that repeats every week
    And the member's notifications say once that the new huddl repeats every week

  Scenario: Adding dates to a series sends one message
    Given the owner scheduled a weekly series
    When the owner extends the series by 3 weeks
    Then the member gets one email, about 3 more dates
    And that email opens the first of the new dates

  Scenario: The person who made a huddl isn't told about it when someone else publishes it
    Given the organizer drafted a huddl
    When the owner publishes the draft
    Then the member gets one email, about the new huddl
    And the organizer gets no email

  Scenario: A member who hasn't RSVPd hears again a week before
    Given the owner scheduled "Catan" for 3 weeks from now
    When "Catan" is 1 week away and reminders go out
    Then the member gets one email, saying "Catan" is coming up
    And the organizer gets one email, saying "Catan" is coming up
    And the owner, who is going, hears nothing
    When "Catan" is 1 day away and reminders go out
    Then the member hears nothing

  Scenario: Members who have a spot, or are waiting for one, don't hear again
    Given the owner scheduled "Catan" for 3 weeks from now, with room for 2 people
    And the organizer RSVPs to "Catan"
    And the member joins the waitlist for "Catan"
    When "Catan" is 1 week away and reminders go out
    Then the organizer hears nothing
    And the member hears nothing

  Scenario: A message already on its way stops when the member joins the waitlist
    Given the owner scheduled "Catan" for 3 weeks from now, with room for 2 people
    And the organizer RSVPs to "Catan"
    When "Catan" is 1 week away and reminders go out
    And the member joins the waitlist for "Catan"
    Then the member hears nothing

  Scenario: The person who made a huddl isn't told it's coming up
    Given the owner scheduled "Catan" for 3 weeks from now
    And the owner gives up their spot on "Catan"
    When "Catan" is 1 week away and reminders go out
    Then the owner hears nothing

  Scenario: A huddl announced less than a week ahead isn't announced twice
    Given the organizer drafted "Catan" for 3 weeks from now
    When "Catan" is 1 week away
    And the owner publishes the draft
    Then the member gets one email, about the new huddl
    When reminders go out
    Then the member hears nothing

  Scenario: Members choose when they hear again
    Given the member chose to hear about new huddlz 2 weeks and 1 day before
    And the owner scheduled "Catan" for 3 weeks from now
    When "Catan" is 1 week away and reminders go out
    Then the member hears nothing
    When "Catan" is 1 day away and reminders go out
    Then the member gets one email, saying "Catan" is coming up

  Scenario: A member doesn't hear from an organizer they blocked
    Given the member blocked the owner
    And the owner scheduled "Catan" for 3 weeks from now
    Then the member hears nothing
    When "Catan" is 1 week away and reminders go out
    Then the member hears nothing
